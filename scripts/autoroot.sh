#!/bin/bash
#####################################################################
# NOH-AN00 autoroot watcher (PC side, Git Bash)
#
# Detects a fresh boot via /proc/uptime monotonicity (NOT boot_id: the
# exploit rewrites sysctl_bootid). On each new boot it re-runs the full
# chain that was verified working on 2026-12-07:
#   exploit root -> Magisk live setup -> ZN inject -> Vector -> vectord
#
# Crash guard: if a boot is "armed" (new boot, chain attempted) but not
# "stable" (stack verified) for MAX_UNSTABLE consecutive boots, it
# disables zygisksu + zygisk_vector to stop a reboot loop.
#
# Usage:
#   bash autoroot.sh start     # start background watcher (single instance)
#   bash autoroot.sh stop      # stop it
#   bash autoroot.sh status    # show runtime + last log lines
#   bash autoroot.sh once      # process one boot cycle in foreground (test)
#####################################################################
export MSYS_NO_PATHCONV=1
# Device serial: set NOH_DEVICE=<serial> to pin a specific device, otherwise
# auto-detect the first connected non-emulator device.
DEV="${NOH_DEVICE:-$(adb devices 2>/dev/null | awk '$2=="device" && $1 !~ /^emulator-/ {print $1; exit}')}"
HERE="$(cd "$(dirname "$0")" && pwd)"
LOG="$HERE/autoroot.log"
STATE="$HERE/autoroot.state"
LOCK="$HERE/.autoroot.lock"
POLL="${AUTOROOT_POLL:-15}"          # seconds between boot checks
BOOT_GAP=30                          # uptime drop >= this => fresh boot
MAX_UNSTABLE="${AUTOROOT_MAX_UNSTABLE:-2}"
STABLE_HOLD=8                        # seconds to confirm a stable boot

say() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"; }
adbsh() { adb -s "$DEV" shell "$1" 2>/dev/null; }

wait_online() {
  local j
  for j in $(seq 1 90); do
    if adb devices 2>/dev/null | grep -q "^${DEV}[[:space:]].*device$"; then
      [ "$(adbsh 'getprop sys.boot_completed' | tr -d '\r')" = "1" ] && return 0
    fi
    sleep 2
  done
  return 1
}

get_uptime() { adbsh 'cat /proc/uptime' | awk '{print $1}'; }

# ---- single instance lock ---------------------------------------------
acquire_lock() {
  if [ -e "$LOCK" ]; then
    local pid; pid=$(cat "$LOCK" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      echo "watcher already running (pid=$pid)"; return 1
    fi
    rm -f "$LOCK" 2>/dev/null
  fi
  echo $$ > "$LOCK"
  return 0
}
release_lock() { rm -f "$LOCK"; }

# ---- state (persist across restarts) -----------------------------------
load_state() {
  LAST_UP=0; STREAK=0; PHASE="idle"; LAST_BOOT=""
  [ -f "$STATE" ] && . "$STATE" 2>/dev/null
  # sanitize
  case "$STREAK" in ''|*[!0-9]*) STREAK=0;; esac
}
save_state() {
  cat > "$STATE" <<EOF
LAST_UP=${LAST_UP}
STREAK=${STREAK}
PHASE=${PHASE}
LAST_BOOT=${LAST_BOOT}
EOF
}

# ---- helpers -----------------------------------------------------------
# Run a local probe script via native su (file-based, avoids nested-quote
# expansion by the host shell). Returns script stdout.
nsu_probe() {
  local script="$1" tout="${2:-30}"
  python "$HERE/nsu.py" "$script" "$tout" 2>/dev/null
}

native_su_ok() {
  [ "$(nsu_probe "$HERE/probe_stack.sh" 30 2>/dev/null | grep '^R=' | cut -d= -f2 | tr -d '\r\n')" = "0" ]
}
file_root_ok() {
  local r; r=$(adbsh '/data/local/tmp/su -c "id -u" 2>/dev/null' | tr -d '\r\n')
  [ "$r" = "0" ]
}

# Verify the complete stack is up (single probe, no repeated su round-trips).
stack_ok() {
  local out; out=$(nsu_probe "$HERE/probe_stack.sh" 40 2>/dev/null)
  echo "$out" | grep -q '^R=0' && \
  echo "$out" | grep -qE '^M=[0-9]' && \
  echo "$out" | grep -qE '^V=[0-9]' && \
  echo "$out" | grep -qE '^L=[1-9]' && \
  echo "$out" | grep -qE '^X=[1-9]'
}

clean_channel() {
  adbsh "rm -rf /data/local/tmp/root_owner; rm -f /data/local/tmp/root_cmd /data/local/tmp/root_done /data/local/tmp/root_out /data/local/tmp/.cve_miscfops_poison /data/local/tmp/exp_detached.log /data/local/tmp/exp.log" >/dev/null 2>&1
}

# ---- full recovery chain for one fresh boot ----------------------------
run_chain() {
  say "CHAIN START -- re-rooting this boot"
  PHASE="armed"; save_state

  wait_online || { say "CHAIN ABORT: device offline"; STREAK=$((STREAK+1)); save_state; return 1; }
  clean_channel

  # Step 1: re-root (retry_root.sh re-leaks base each boot, single instance)
  say "[1/5] exploit root (retry_root.sh, up to 8 boots)"
  ( cd "$HERE" && bash retry_root.sh 8 >> "$LOG" 2>&1 )
  if ! grep -q "ROOT CONFIRMED" "$HERE/retry_root.log" 2>/dev/null; then
    say "[1/5] FAILED: no ROOT CONFIRMED"
    STREAK=$((STREAK+1)); save_state; return 1
  fi
  say "[1/5] OK: root confirmed"
  sleep 2

  # Step 2: file-root is alive now; first Magisk setup up (native su becomes available)
  say "[2/5] Magisk live setup (first pass, via file-root)"
  python "$HERE/rootdo.py" 'cd /data/local/tmp/magisk-adb && FORCE=1 sh setup.sh up' 200 >> "$LOG" 2>&1
  if ! native_su_ok; then
    say "[2/5] retry native su check after 3s"
    sleep 3
  fi
  if ! native_su_ok; then
    say "[2/5] FAILED: native su not up"
    STREAK=$((STREAK+1)); save_state; return 1
  fi
  say "[2/5] OK: magiskd + native su"

  # Step 3: ensure zygisk=0, install ZN, setup up (inject)
  say "[3/5] Zygisk Next install + inject"
  python "$HERE/nsu.py" "$HERE/step_zn.sh" 180 >> "$LOG" 2>&1
  python "$HERE/nsu.py" "$HERE/step_setup1.sh" 200 >> "$LOG" 2>&1
  # verify injection (via file-based probe, no nested quotes)
  local inj; inj=$(nsu_probe "$HERE/probe_inject.sh" 30 2>/dev/null | grep '^L=' | cut -d= -f2 | tr -d '\r\n')
  case "$inj" in ''|*[!0-9]*) inj=0;; esac
  if [ "$inj" -lt 1 ]; then
    say "[3/5] WARN: no libzygisk in zygote maps (inj=$inj)"
  else
    say "[3/5] OK: libzygisk x$inj in zygote"
  fi

  # Step 4: Vector + setup up + vectord
  say "[4/5] Vector install + load + vectord"
  python "$HERE/nsu.py" "$HERE/step_vector.sh" 220 >> "$LOG" 2>&1
  python "$HERE/nsu.py" "$HERE/step_vectord.sh" 180 >> "$LOG" 2>&1
  python "$HERE/nsu.py" "$HERE/step_manager.sh" 120 >> "$LOG" 2>&1

  # Step 5: verify full stack
  say "[5/5] verifying stack"
  sleep "$STABLE_HOLD"
  if stack_ok; then
    say "[5/5] STABLE -- full stack up"
    PHASE="stable"; STREAK=0; save_state
    return 0
  else
    say "[5/5] UNSTABLE -- stack verification failed"
    STREAK=$((STREAK+1)); save_state
    return 1
  fi
}

# ---- crash guard -------------------------------------------------------
maybe_guard() {
  if [ "$STREAK" -ge "$MAX_UNSTABLE" ]; then
    say "GUARD: $STREAK consecutive unstable boots -- disabling ZN/Vector"
    if native_su_ok; then
      python "$HERE/nsu.py" "$HERE/guard_disable.sh" 60 >> "$LOG" 2>&1
      say "GUARD: modules disabled, streak reset"
      STREAK=0; PHASE="guarded"; save_state
    else
      say "GUARD: cannot disable (no native su), will retry next boot"
    fi
  fi
}

# ---- main loop ---------------------------------------------------------
process_boot() {
  local up; up=$(get_uptime)
  case "$up" in ''|*[!0-9.]*) say "bad uptime '$up', skip"; return;; esac

  # fresh boot detection: uptime dropped significantly
  if awk -v c="$up" -v p="$LAST_UP" 'BEGIN{exit !(c < p-30)}'; then
    say "NEW BOOT detected: uptime $LAST_UP -> $up"
    LAST_BOOT="$(date '+%m-%d %H:%M:%S')"
    maybe_guard
    run_chain
    LAST_UP=$(get_uptime); save_state
  else
    # no new boot: just refresh baseline if it grew (normal time flow)
    LAST_UP="$up"; save_state
  fi
}

loop_forever() {
  say "=== autoroot watcher START pid=$$ ==="
  load_state
  # on first launch: establish baseline, do NOT force a chain (avoid double-run)
  if [ "$LAST_UP" = "0" ]; then
    wait_online || { say "device offline at startup, will retry"; }
    LAST_UP=$(get_uptime); save_state
    say "baseline uptime=$LAST_UP established"
  fi
  trap 'say "watcher STOP pid=$$"; release_lock; exit 0' INT TERM
  while true; do
    process_boot
    sleep "$POLL"
  done
}

# ---- CLI ---------------------------------------------------------------
case "${1:-}" in
  start)
    # Check for an existing live watcher, but DO NOT write the lock here —
    # the __loop child acquires it itself with its own pid.
    if [ -e "$LOCK" ]; then
      _pid=$(cat "$LOCK" 2>/dev/null)
      if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
        echo "watcher already running (pid=$_pid)"; exit 1
      fi
      rm -f "$LOCK"
    fi
    nohup bash "$0" __loop </dev/null >>"$LOG" 2>&1 &
    _newpid=$!
    sleep 2
    say "watcher launched in background (pid=$_newpid)"
    ;;
  __loop)
    acquire_lock || exit 1
    loop_forever
    ;;
  once)
    load_state
    wait_online || { say "device offline"; exit 1; }
    run_chain
    ;;
  stop)
    if [ -f "$LOCK" ]; then
      pid=$(cat "$LOCK" 2>/dev/null)
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null && say "sent stop to pid=$pid"
      else
        say "stale lock, removing"
      fi
      rm -f "$LOCK"
    else
      echo "watcher not running"
    fi
    ;;
  guard)
    load_state
    native_su_ok && python "$HERE/nsu.py" "$HERE/guard_disable.sh" 60 || echo "no native su"
    ;;
  status)
    echo "=== autoroot watcher status ==="
    if [ -f "$LOCK" ]; then
      pid=$(cat "$LOCK" 2>/dev/null)
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        echo "watcher: RUNNING (pid=$pid)"
      else
        echo "watcher: STALE lock (pid=$pid)"
      fi
    else
      echo "watcher: NOT RUNNING"
    fi
    [ -f "$STATE" ] && { echo "--- state ---"; cat "$STATE"; }
    echo "--- last 15 log lines ---"
    tail -15 "$LOG" 2>/dev/null
    ;;
  *)
    echo "Usage: bash autoroot.sh {start|stop|status|once|guard}"
    echo "  start  - launch background watcher (single instance)"
    echo "  stop   - stop the watcher"
    echo "  status - show runtime state + log tail"
    echo "  once   - run one full recovery chain in foreground (test)"
    echo "  guard  - manually disable ZN/Vector (emergency)"
    ;;
esac
