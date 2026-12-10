#!/usr/bin/env python3
"""Run a shell script through native Magisk su (/debug_ramdisk/su), synchronously.
Usage: python nsu.py <path_to_local_script.sh> [timeout_seconds]
The script content is pushed to the device and run with: su -c 'sh <script>'.
"""
import os
import subprocess
import sys


def _detect_device():
    d = os.environ.get("NOH_DEVICE", "").strip()
    if d:
        return d
    out = subprocess.run(["adb", "devices"], capture_output=True, text=True).stdout
    for line in out.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device" and not parts[0].startswith("emulator-"):
            return parts[0]
    return ""


DEV = _detect_device()
REMOTE = "/data/local/tmp/_nsu_cmd.sh"


def adb(args, input_text=None, timeout=None):
    return subprocess.run(
        ["adb", "-s", DEV] + args,
        input=input_text,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def main():
    if len(sys.argv) < 2:
        print("usage: nsu.py <local_script.sh> [timeout]", file=sys.stderr)
        sys.exit(2)
    local = sys.argv[1]
    timeout = int(sys.argv[2]) if len(sys.argv) > 2 else 180
    with open(local, "r", encoding="utf-8") as f:
        body = f.read()

    # push script content via stdin to avoid shell quoting issues
    adb(["shell", f"cat > {REMOTE}"], input_text=body)
    adb(["shell", f"chmod 755 {REMOTE}"])
    print(f"[nsu] running {local} via native su (timeout {timeout}s) ...", flush=True)
    r = adb(["shell", f"/debug_ramdisk/su -c 'sh {REMOTE}'"], timeout=timeout)
    print(r.stdout, end="" if r.stdout.endswith("\n") else "\n", flush=True)
    if r.stderr:
        print("[nsu] stderr:", r.stderr, file=sys.stderr, flush=True)
    sys.exit(r.returncode)


if __name__ == "__main__":
    main()
