<#
.SYNOPSIS
    NOH-AN00 autoroot watcher (Windows PowerShell, host side).

.DESCRIPTION
    Detects a fresh boot via /proc/uptime monotonicity (NOT boot_id: the
    exploit rewrites sysctl_bootid). On each new boot it runs the full chain
    verified on 2026-12-07: exploit root -> Magisk live -> ZN -> Vector.

    Crash guard: after MAX_UNSTABLE consecutive unstable boots, disables
    zygisksu + zygisk_vector to stop a reboot loop.

    PowerShell is used instead of a Git Bash background loop because the
    latter exhausts Cygwin fork handles on Windows (fork: Resource
    temporarily unavailable).

.PARAMETER Daemon
    Run forever, polling every POLL seconds (default 15).

.PARAMETER Once
    Process one boot cycle if a fresh boot is detected, then exit.
    Ideal for a Windows Scheduled Task that fires every few minutes.

.PARAMETER Status
    Print watcher state + last log lines.

.PARAMETER InstallTask
    Register a Windows Scheduled Task that runs "-Once" every 5 minutes
    and at logon. Requires no admin for the current user.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\autoroot.ps1 -Daemon
    powershell -NoProfile -ExecutionPolicy Bypass -File .\autoroot.ps1 -Once
    powershell -NoProfile -ExecutionPolicy Bypass -File .\autoroot.ps1 -Status
    powershell -NoProfile -ExecutionPolicy Bypass -File .\autoroot.ps1 -InstallTask
#>
param(
    [switch]$Daemon,
    [switch]$Once,
    [switch]$Status,
    [switch]$InstallTask
)

$ErrorActionPreference = "Continue"
$HERE = Split-Path -Parent $MyInvocation.MyCommand.Path

# Device serial: set $env:NOH_DEVICE to pin a device, otherwise auto-detect
# the first connected non-emulator device.
$DEV = $env:NOH_DEVICE
if (-not $DEV) {
    $devs = & adb devices 2>$null
    foreach ($ln in $devs) {
        $m = [regex]::Match([string]$ln, '^(\S+)\s+device\b')
        if ($m.Success -and $m.Groups[1].Value -notlike 'emulator-*') {
            $DEV = $m.Groups[1].Value; break
        }
    }
}
if (-not $DEV) { Write-Host "no device found: connect via USB or set NOH_DEVICE env var"; exit 1 }

$LOG  = Join-Path $HERE "autoroot.log"
$STATE = Join-Path $HERE "autoroot.state"
$LOCK = Join-Path $HERE ".autoroot.lock"
$POLL = 15
$BOOT_GAP = 30          # uptime drop >= 30s => fresh boot
$MAX_UNSTABLE = 12
# Locate bash: explicit env override, then PATH, then common Git for Windows paths.
$BASH = $env:NOH_BASH
if (-not $BASH) {
    $cmd = Get-Command bash -ErrorAction SilentlyContinue
    if ($cmd) { $BASH = $cmd.Source } else {
        foreach ($cand in @(
            "C:\Program Files\Git\bin\bash.exe",
            "C:\Program Files\Git\usr\bin\bash.exe",
            "C:\Program Files (x86)\Git\bin\bash.exe"
        )) { if (Test-Path $cand) { $BASH = $cand; break } }
    }
}
if (-not $BASH) { Write-Host "bash not found: install Git for Windows or set NOH_BASH env var"; exit 1 }

function Say([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $m
    Write-Host $line
    Add-Content -Path $LOG -Value $line -Encoding UTF8
}

function AdbSh([string]$adbArgs) {
    $out = & adb -s $DEV shell $adbArgs 2>$null
    return ($out -join "`n")
}

function Wait-Online([int]$tries = 90) {
    for ($i = 0; $i -lt $tries; $i++) {
        # PowerShell flattens native output lines: "...9966device" (no space).
        # Match serial followed by literal 'device' OR the offline marker absent.
        $devs = (& adb devices 2>$null) -join "`n"
        $hasDev = $devs -match [regex]::Escape($DEV)
        $hasState = $devs -match "device"
        if ($hasDev -and $hasState) {
            $bc = (AdbSh "getprop sys.boot_completed").Trim()
            if ($bc -eq "1") { return $true }
            if ($i -eq 0) { Say "wait_online: dev ok, boot_completed=[$bc], retrying" }
        } elseif ($i -eq 0) {
            Say "wait_online: adb devices output=$devs | hasDev=$hasDev hasState=$hasState"
        }
        Start-Sleep -Seconds 1
    }
    Say "wait_online: TIMEOUT after $tries tries"
    return $false
}

function Get-Uptime {
    $u = (AdbSh "cat /proc/uptime").Trim()
    if ($u -match '^([\d.]+)') { return [double]$Matches[1] }
    return -1
}

# ---- state (JSON) -------------------------------------------------------
function Load-State {
    $default = @{ last_up = 0; streak = 0; phase = "idle"; last_boot = ""; boot_id = "" }
    if (Test-Path $STATE) {
        try {
            $j = Get-Content $STATE -Raw -Encoding UTF8 | ConvertFrom-Json
            return @{
                last_up = [double]$j.last_up
                streak = [int]$j.streak
                phase = [string]$j.phase
                last_boot = [string]$j.last_boot
                boot_id = [string]$j.boot_id
            }
        } catch { return $default }
    }
    return $default
}
function Save-State([hashtable]$s) {
    $s | ConvertTo-Json -Compress | Set-Content $STATE -Encoding UTF8
}

# ---- single-instance lock (runs across processes) ----------------------
function Acquire-Lock {
    if (Test-Path $LOCK) {
        $lockPid = (Get-Content $LOCK -Raw).Trim()
        if ($lockPid -match '^\d+$') {
            $p = Get-Process -Id ([int]$lockPid) -ErrorAction SilentlyContinue
            if ($p) { return $false }
        }
        Remove-Item $LOCK -Force -ErrorAction SilentlyContinue
    }
    $PID | Set-Content $LOCK -Encoding UTF8
    return $true
}
function Release-Lock { Remove-Item $LOCK -Force -ErrorAction SilentlyContinue }

# ---- run a probe script via native su ----------------------------------
function NSU-Probe([string]$script, [int]$timeout = 40) {
    $py = "python"
    $out = & $py (Join-Path $HERE "nsu.py") $script $timeout 2>$null
    return ($out -join "`n")
}

function Native-Su-Ok {
    $o = NSU-Probe (Join-Path $HERE "probe_stack.sh") 30
    if ($o -match '(?m)^R=0\s*$') { return $true }
    return $false
}

function Stack-Ok {
    $o = NSU-Probe (Join-Path $HERE "probe_stack.sh") 40
    $r = $o -match '(?m)^R=0\s*$'
    $m = $o -match '(?m)^M=\d+\s*$'
    $v = $o -match '(?m)^V=\d+\s*$'
    $l = $o -match '(?m)^L=[1-9]\d*\s*$'
    $x = $o -match '(?m)^X=[1-9]\d*\s*$'
    return ($r -and $m -and $v -and $l -and $x)
}

# ---- shell helper: run a bash script in the OTA dir ---------------------
# Synchronous (no Start-Job): the PowerShell process itself waits, which
# avoids both Cygwin fork exhaustion and cross-job scope issues.
function Run-Bash([string]$script, [string]$arg = "") {
    $argPart = if ($arg) { " $arg" } else { "" }
    $cmd = "cd '$HERE'; export MSYS_NO_PATHCONV=1; bash '$script'$argPart"
    $out = & $BASH -c $cmd 2>&1
    return ($out -join "`n")
}

# ---- full recovery chain -----------------------------------------------
# Wrapper: retry the whole chain in ONE invocation. The Magisk tmpfs mount
# on /debug_ramdisk is probabilistic on this HarmonyOS build (fails with
# Permission denied on most boots), so a single 5-min task tick is not
# enough. Loop up to $MAX_ROUNDS boots inside one run; reboot between rounds.
function Invoke-Chain-With-Retry([hashtable]$st) {
    $MAX_ROUNDS = 4
    for ($round = 1; $round -le $MAX_ROUNDS; $round++) {
        Say "=== CHAIN ROUND $round/$MAX_ROUNDS ==="
        $ok = Invoke-Chain $st
        if ($ok) { return $true }
        if ($round -lt $MAX_ROUNDS) {
            Say "round $round failed -- rebooting for round $($round+1)"
            [void](& adb -s $DEV reboot 2>$null)
            $st.last_up = 99999; Save-State $st
            [void](Wait-Online)
        }
    }
    return $false
}

function Invoke-Chain([hashtable]$st) {
    Say "CHAIN START -- re-rooting this boot"
    $st.phase = "armed"; Save-State $st

    if (-not (Wait-Online)) { Say "CHAIN ABORT: device offline"; $st.streak++; Save-State $st; return $false }

    # clean stale root channel state
    [void](AdbSh "rm -rf /data/local/tmp/root_owner; rm -f /data/local/tmp/root_cmd /data/local/tmp/root_done /data/local/tmp/root_out /data/local/tmp/.cve_miscfops_poison /data/local/tmp/exp_detached.log")

    # [1/5] re-root
    Say "[1/5] exploit root (retry_root.sh, up to 8 boots)"
    $r1 = Run-Bash "retry_root.sh" "8" 600
    Add-Content -Path $LOG -Value $r1 -Encoding UTF8
    $rootlog = Join-Path $HERE "retry_root.log"
    $confirmed = (Test-Path $rootlog) -and (Select-String -Path $rootlog -Pattern "ROOT CONFIRMED" -Quiet)
    if (-not $confirmed) { Say "[1/5] FAILED: no ROOT CONFIRMED"; $st.streak++; Save-State $st; return $false }
    Say "[1/5] OK: root confirmed"

    # [1/5b] CRITICAL (root cause found 2026-12-07 22:40): ROOT CONFIRMED
    # (uid=0) does NOT mean SELinux permissive is live. The hvc3 fake-policydb
    # redirect is installed asynchronously AFTER root; the file-root runner may
    # report uid=0 while the policy is still Enforcing. Mounting tmpfs on
    # /debug_ramdisk before permissive is live => "Permission denied" (the
    # "probabilistic mount failure" was actually this race). Wait for a
    # permissive-only operation (write to /data/system) to succeed. If it
    # never does, this boot's CFI/permissive stage lost -> reboot and retry.
    $py0 = "python"
    $permReady = $false
    for ($w = 1; $w -le 12; $w++) {
        $pk = & $py0 (Join-Path $HERE "rootdo.py") 'touch /data/system/.autoroot_permtest 2>/dev/null && rm -f /data/system/.autoroot_permtest && echo PERMISSIVE_OK || echo PERMISSIVE_NO' 20 2>$null
        if (($pk -join "`n") -match "PERMISSIVE_OK") { $permReady = $true; break }
        Say "[1/5b] permissive not live yet (check $w/12), waiting 5s"
        Start-Sleep -Seconds 5
    }
    if (-not $permReady) {
        Say "[1/5b] FAILED: permissive never came up on this boot (CFI stage lost) -- will reboot"
        $st.streak++; Save-State $st
        return $false
    }
    Say "[1/5b] OK: SELinux permissive live (/data/system writable)"
    Start-Sleep -Seconds 2

    # [2/5] first Magisk setup via file-root -> native su comes up.
    # CRITICAL: umount -l /debug_ramdisk first. Without it the tmpfs mount
    # fails with "Permission denied" on this HarmonyOS build (verified
    # 2026-12-07: same setup succeeds only after an explicit umount).
    Say "[2/5] Magisk live setup (first pass)"
    $py = "python"
    # CRITICAL sequencing (verified 2026-12-07): on this HarmonyOS build the
    # setup script's own mount of /debug_ramdisk fails Permission denied unless
    # /debug_ramdisk was ALREADY turned into a tmpfs mountpoint by a separate
    # prior root command. Do umount+mount as its own rootdo call first, then
    # run setup in a second call.
    $pre = & $py (Join-Path $HERE "rootdo.py") 'umount -l /debug_ramdisk 2>/dev/null; mount -t tmpfs -o mode=0755 magisk /debug_ramdisk 2>&1; grep -q " /debug_ramdisk " /proc/mounts && echo TMPFS_READY || echo TMPFS_FAIL' 40 2>$null
    Add-Content -Path $LOG -Value ($pre -join "`n") -Encoding UTF8
    if (($pre -join "`n") -notmatch "TMPFS_READY") {
        Say "[2/5] WARN: pre-mount did not report TMPFS_READY"
    }
    Start-Sleep -Seconds 2
    $setup = & $py (Join-Path $HERE "rootdo.py") 'cd /data/local/tmp/magisk-adb && FORCE=1 sh setup.sh up' 200 2>$null
    Add-Content -Path $LOG -Value ($setup -join "`n") -Encoding UTF8
    Start-Sleep -Seconds 3
    if (-not (Native-Su-Ok)) {
        Say "[2/5] FAILED: native su not up (mount blocked on this boot)"
        $st.streak++; Save-State $st
        return $false
    }
    Say "[2/5] OK: magiskd + native su"

    # [3/5] ZN install + inject
    Say "[3/5] Zygisk Next install + inject"
    foreach ($s in @("step_zn.sh", "step_setup1.sh")) {
        $o = & $py (Join-Path $HERE "nsu.py") (Join-Path $HERE $s) 200 2>$null
        Add-Content -Path $LOG -Value ($o -join "`n") -Encoding UTF8
    }
    $inj = NSU-Probe (Join-Path $HERE "probe_inject.sh") 30
    $injCount = if ($inj -match '(?m)^L=(\d+)') { [int]$Matches[1] } else { 0 }
    if ($injCount -lt 1) { Say "[3/5] WARN: no libzygisk in zygote (L=$injCount)" }
    else { Say "[3/5] OK: libzygisk x inj=$injCount" }

    # [4/5] Vector + vectord + manager
    Say "[4/5] Vector install + load + vectord"
    foreach ($s in @("step_vector.sh", "step_vectord.sh", "step_manager.sh")) {
        $o = & $py (Join-Path $HERE "nsu.py") (Join-Path $HERE $s) 220 2>$null
        Add-Content -Path $LOG -Value ($o -join "`n") -Encoding UTF8
    }

    # [5/5] verify
    Say "[5/5] verifying stack"
    Start-Sleep -Seconds 8
    if (Stack-Ok) {
        Say "[5/5] STABLE -- full stack up"
        $st.phase = "stable"; $st.streak = 0; Save-State $st
        return $true
    } else {
        Say "[5/5] UNSTABLE -- stack verification failed"
        $st.streak++; Save-State $st
        return $false
    }
}

function Invoke-Guard([hashtable]$st) {
    if ($st.streak -ge $MAX_UNSTABLE) {
        Say "GUARD: $($st.streak) consecutive unstable boots -- disabling ZN/Vector"
        if (Native-Su-Ok) {
            $py = "python"
            $o = & $py (Join-Path $HERE "nsu.py") (Join-Path $HERE "guard_disable.sh") 60 2>$null
            Add-Content -Path $LOG -Value ($o -join "`n") -Encoding UTF8
            Say "GUARD: modules disabled"
            $st.streak = 0; $st.phase = "guarded"; Save-State $st
        } else {
            Say "GUARD: cannot disable (no native su), retry next boot"
        }
    }
}

function Process-Boot([hashtable]$st) {
    if (-not (Wait-Online)) { Say "device offline"; return }

    # Authority is the STACK ITSELF, not just uptime: if the full stack is
    # up, nothing to do (avoids re-running exploit on the same boot).
    if (Stack-Ok) {
        $st.last_up = Get-Uptime
        if ($st.phase -ne "stable") { Say "stack already stable"; $st.phase = "stable"; $st.streak = 0 }
        Save-State $st
        return
    }

    $up = Get-Uptime
    if ($up -lt 0) { Say "bad uptime"; return }
    $freshBoot = ($st.last_up -gt 0 -and $up -lt ($st.last_up - $BOOT_GAP))
    $firstRun = ($st.last_up -le 0)

    # Mounting the Magisk tmpfs on /debug_ramdisk only works in the early
    # boot window on this HarmonyOS build (later the ROM locks it down).
    # If the stack is down on an already-aged boot, reboot into a fresh
    # window first. Guard with a one-shot flag so we reboot at most once
    # per aged boot.
    $EARLY_WINDOW = 120
    $needReboot = (($freshBoot -or $firstRun) -and $up -gt $EARLY_WINDOW) -or
                  ((-not $freshBoot) -and (-not $firstRun) -and $up -gt $EARLY_WINDOW)
    if ($needReboot) {
        Say "stack down on aged boot (uptime=$up > $EARLY_WINDOW) -- rebooting into early window"
        [void](& adb -s $DEV reboot 2>$null)
        $st.last_up = 99999   # force fresh detection on next check
        Save-State $st
        [void](Wait-Online)
        $up = Get-Uptime
        $freshBoot = $true
        $firstRun = $false
    }

    if ($freshBoot -or $firstRun) {
        $bid = (AdbSh "cat /proc/sys/kernel/random/boot_id").Trim()
        Say "RECOVERY TRIGGER: uptime=$up last=$($st.last_up) fresh=$freshBoot first=$firstRun bootid=$bid"
        $st.last_boot = Get-Date -Format "MM-dd HH:mm:ss"
        $st.boot_id = $bid
        Invoke-Guard $st
        [void](Invoke-Chain-With-Retry $st)
        $st.last_up = Get-Uptime
        Save-State $st
    } else {
        # stack down but same boot and no fresh trigger: defer
        Say "stack down, no fresh boot (up=$up last=$($st.last_up)) -- waiting"
        $st.last_up = $up
        Save-State $st
    }
}

# ---- CLI ----------------------------------------------------------------
switch ($true) {
    $InstallTask {
        $taskName = "NOH-AN00-Autoroot"
        $action = New-ScheduledTaskAction -Execute "powershell.exe" `
            -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`" -Once"
        $trigger = New-ScheduledTaskTrigger -AtLogOn
        $rep = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 20)
        try {
            Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($trigger, $rep) -Settings $settings -Force | Out-Null
            Say "Scheduled task '$taskName' registered (at logon + every 5 min)"
        } catch { Say "InstallTask FAILED: $_" }
    }
    $Status {
        Write-Host "=== autoroot watcher status ==="
        if (Test-Path $LOCK) {
            $lockPid = (Get-Content $LOCK -Raw).Trim()
            $p = Get-Process -Id ([int]$lockPid) -ErrorAction SilentlyContinue
            if ($p) { Write-Host "watcher: RUNNING (pid=$lockPid)" } else { Write-Host "watcher: STALE lock (pid=$lockPid)" }
        } else { Write-Host "watcher: NOT RUNNING" }
        if (Test-Path $STATE) { Write-Host "--- state ---"; Get-Content $STATE -Raw -Encoding UTF8 }
        Write-Host "--- last 15 log lines ---"
        if (Test-Path $LOG) { Get-Content $LOG -Encoding UTF8 | Select-Object -Last 15 }
    }
    $Daemon {
        if (-not (Acquire-Lock)) { Say "watcher already running"; exit 1 }
        Say "=== autoroot watcher DAEMON START pid=$PID ==="
        try {
            while ($true) {
                $st = Load-State
                Process-Boot $st
                Start-Sleep -Seconds $POLL
            }
        } finally { Release-Lock }
    }
    $Once {
        if (-not (Acquire-Lock)) { Say "another watcher holds lock, skip"; exit 0 }
        try {
            $st = Load-State
            Process-Boot $st
        } finally { Release-Lock }
    }
    default {
        Write-Host "Usage: autoroot.ps1 {-Daemon|-Once|-Status|-InstallTask}"
        Write-Host "  -Daemon      - long-running watcher loop"
        Write-Host "  -Once        - single boot check (for Scheduled Task)"
        Write-Host "  -Status      - show state + log tail"
        Write-Host "  -InstallTask - register Windows Scheduled Task (logon + every 5 min)"
    }
}
