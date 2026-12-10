#!/usr/bin/env python3
"""Multi-range parallel downloader with resume and hash verification."""
import os, sys, json, time, hashlib, urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

URL = "http://update.dbankcdn.com/download/data/pub_13/HWHOTA_hota_900_9/44/v3/iPMHQaoCRfy28T43cIWAag/full/update_full_base.zip"
TOTAL = 5899895052
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "update_full_base.zip")
STATE = OUT + ".parts.json"
SEG = 48 * 1024 * 1024   # 48 MiB per segment
WORKERS = 16
EXPECT_MD5 = "2F1E1738DEBC0F255CCA9BD68A5200AE"
EXPECT_SHA = "23BB308F3E98D4AFBA05F670CFDE4A544CD222F8C2073380145D88118F309BA0"

nseg = (TOTAL + SEG - 1) // SEG

def load_state():
    if os.path.exists(STATE):
        try:
            return json.load(open(STATE))
        except Exception:
            pass
    return {}

def save_state(st):
    tmp = STATE + ".tmp"
    json.dump(st, open(tmp, "w"))
    os.replace(tmp, STATE)

def fetch(seg_id, st):
    start = seg_id * SEG
    end = min(start + SEG, TOTAL) - 1
    want = end - start + 1
    partfile = OUT + ".p%03d" % seg_id
    if st.get(str(seg_id)) == want and os.path.exists(partfile) and os.path.getsize(partfile) == want:
        return seg_id, want, "cached"
    last = None
    for attempt in range(6):
        try:
            req = urllib.request.Request(URL, headers={"Range": "bytes=%d-%d" % (start, end)})
            with urllib.request.urlopen(req, timeout=60) as r:
                data = r.read()
            if len(data) != want:
                raise IOError("got %d want %d" % (len(data), want))
            with open(partfile, "wb") as f:
                f.write(data)
            return seg_id, want, "ok"
        except Exception as e:
            last = e
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError("seg %d failed: %s" % (seg_id, last))

def main():
    st = load_state()
    # pre-allocate
    if not os.path.exists(OUT) or os.path.getsize(OUT) != TOTAL:
        with open(OUT, "wb") as f:
            f.truncate(TOTAL)
    todo = [i for i in range(nseg) if st.get(str(i)) != min(SEG, TOTAL - i * SEG)]
    print("total segments=%d todo=%d workers=%d" % (nseg, len(todo), WORKERS), flush=True)
    t0 = time.time()
    done_bytes = 0
    with ThreadPoolExecutor(max_workers=WORKERS) as ex:
        futs = {ex.submit(fetch, i, st): i for i in todo}
        for n, fut in enumerate(as_completed(futs), 1):
            sid, size, how = fut.result()
            st[str(sid)] = size
            done_bytes += size
            if n % 4 == 0 or n == len(todo):
                save_state(st)
                el = time.time() - t0
                print("seg %d/%d  +%.0fMB  %.1fs  %.1fMB/s" %
                      (n, len(todo), done_bytes / 1048576, el, done_bytes / 1048576 / max(el, 0.1)), flush=True)
    save_state(st)
    # verify all segments present
    missing = [i for i in range(nseg) if st.get(str(i)) != min(SEG, TOTAL - i * SEG)]
    if missing:
        print("MISSING SEGMENTS:", missing, flush=True)
        return 2
    print("merging...", flush=True)
    with open(OUT, "wb") as out:
        for i in range(nseg):
            partfile = OUT + ".p%03d" % i
            with open(partfile, "rb") as pf:
                while True:
                    b = pf.read(4 * 1024 * 1024)
                    if not b:
                        break
                    out.write(b)
    print("size=%d" % os.path.getsize(OUT), flush=True)
    h = hashlib.md5(); s = hashlib.sha256()
    with open(OUT, "rb") as f:
        while True:
            b = f.read(8 * 1024 * 1024)
            if not b:
                break
            h.update(b); s.update(b)
    print("MD5=%s expect=%s %s" % (h.hexdigest().upper(), EXPECT_MD5, "OK" if h.hexdigest().upper() == EXPECT_MD5 else "BAD"), flush=True)
    print("SHA=%s expect=%s %s" % (s.hexdigest().upper(), EXPECT_SHA, "OK" if s.hexdigest().upper() == EXPECT_SHA else "BAD"), flush=True)
    return 0 if h.hexdigest().upper() == EXPECT_MD5 and s.hexdigest().upper() == EXPECT_SHA else 3

if __name__ == "__main__":
    sys.exit(main())
