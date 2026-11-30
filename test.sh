#!/usr/bin/env bash
# Failover test: kill the master while a client is writing, then check recovery.
# PASS = a new master was elected, writes resumed within MAX_GAP seconds, and the
# old master rejoined as a replica.
set -euo pipefail
cd "$(dirname "$0")"
MAX_GAP="${MAX_GAP:-30}"
DC="docker compose"
[ -f .env ] || { echo "Missing .env - run: cp example.env .env  and set REDIS_PASSWORD"; exit 1; }

$DC up -d --wait >/dev/null
OUT="$(mktemp)"
echo "==> Starting write client (45 s)"
$DC --profile test run --rm -T tester > "$OUT" &
CLIENT=$!
until grep -q READY "$OUT" 2>/dev/null; do sleep 1; done
sleep 8
echo "==> Stopping redis-master"
$DC stop redis-master >/dev/null
wait "$CLIENT"
RESULT="$(tail -n 1 "$OUT")"
echo "$RESULT"

echo "==> Restarting old master (should rejoin as replica)"
$DC start redis-master >/dev/null
sleep 20
ROLE="$($DC exec -T redis-master sh -c 'redis-cli info replication | tr -d "\r" | grep ^role:')"
echo "old master: $ROLE"

python3 - "$RESULT" "$MAX_GAP" "$ROLE" <<'PY'
import json, sys
r, max_gap, role = json.loads(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
checks = {
  "new master elected":                r["master_before"] != r["master_after"],
  f"writes resumed <= {max_gap:.0f}s": r["longest_gap_s"] <= max_gap,
  "old master rejoined as replica":    role.strip() == "role:slave",
}
for k, v in checks.items():
    print(("PASS  " if v else "FAIL  ") + k)
print(f"info  acknowledged writes lost: {r['acked_writes_lost']} (Redis replication is asynchronous)")
sys.exit(0 if all(checks.values()) else 1)
PY
