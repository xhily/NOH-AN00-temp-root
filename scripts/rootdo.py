#!/usr/bin/env python3
"""Run a command through the NOH-AN00 root_cmd relay with a long timeout.
Usage: python rootdo.py '<shell command>' [timeout_seconds]
"""
import os
import subprocess
import sys
import time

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
R = "/data/local/tmp"


def adb(args, input_text=None):
    return subprocess.run(
        ["adb", "-s", DEV] + args,
        input=input_text,
        capture_output=True,
        text=True,
    )


def main():
    if len(sys.argv) < 2:
        print("usage: rootdo.py '<cmd>' [timeout]", file=sys.stderr)
        sys.exit(2)
    cmd = sys.argv[1]
    timeout = int(sys.argv[2]) if len(sys.argv) > 2 else 180

    # clear previous result, then write new command via stdin (avoids quote hell)
    adb(["shell", f"rm -f {R}/root_done {R}/root_out"])
    adb(["shell", f"cat > {R}/root_cmd"], input_text=cmd + "\n")
    print(f"[rootdo] cmd written, waiting up to {timeout}s ...", flush=True)

    deadline = time.time() + timeout
    done = False
    while time.time() < deadline:
        q = adb(["shell", f"[ -f {R}/root_done ] && echo 1 || echo 0"])
        if q.stdout.strip() == "1":
            done = True
            break
        time.sleep(2)

    out = adb(["shell", f"cat {R}/root_out 2>/dev/null"]).stdout
    if done:
        print(out, end="" if out.endswith("\n") else "\n", flush=True)
    else:
        print("[rootdo] TIMEOUT waiting for root_done", file=sys.stderr)
        print("[rootdo] partial root_out:", file=sys.stderr)
        print(out, file=sys.stderr, end="", flush=True)
        sys.exit(1)


if __name__ == "__main__":
    main()
