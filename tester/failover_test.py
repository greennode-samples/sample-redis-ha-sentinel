#!/usr/bin/env python3
"""Failover test client.

Writes a numbered key every ~50 ms through Sentinel for DURATION seconds and
reports: which master was used before/after, the longest gap without a
successful write, and how many acknowledged writes are missing afterwards.
The orchestration (stopping the master) is done by ../test.sh.
"""
import json, os, time
from redis.sentinel import Sentinel

DURATION = int(os.environ.get("DURATION", "45"))
PW = os.environ["REDIS_PASSWORD"]
sent = Sentinel([("sentinel-1", 26379), ("sentinel-2", 26379), ("sentinel-3", 26379)],
                socket_timeout=0.5)
master = sent.master_for("mymaster", password=PW, socket_timeout=0.5)
first = sent.discover_master("mymaster")
print("READY", flush=True)

acked, last_ok, max_gap, failures = [], time.time(), 0.0, 0
start = time.time()
i = 0
while time.time() - start < DURATION:
    i += 1
    try:
        master.set(f"k:{i}", i)
        now = time.time()
        max_gap = max(max_gap, now - last_ok)
        last_ok = now
        acked.append(i)
    except Exception:
        failures += 1
    time.sleep(0.05)

time.sleep(2)
last = sent.discover_master("mymaster")
lost = sum(1 for n in acked if master.get(f"k:{n}") is None)
print(json.dumps({"master_before": f"{first[0]}:{first[1]}", "master_after": f"{last[0]}:{last[1]}",
                  "writes_acked": len(acked), "write_errors": failures,
                  "longest_gap_s": round(max_gap, 2), "acked_writes_lost": lost}), flush=True)
