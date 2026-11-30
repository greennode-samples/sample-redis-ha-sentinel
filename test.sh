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

echo "==> Restarting sentinel-1 (must keep the new master, not re-learn the old one)"
$DC restart sentinel-1 >/dev/null
sleep 10
SADDR="$($DC exec -T sentinel-1 sh -c 'redis-cli -p 26379 sentinel get-master-addr-by-name mymaster' | tr -d '\r' | paste -sd: -)"
echo "sentinel-1 reports master: $SADDR"

echo "==> Restarting one replica (must stay attached to the cluster)"
RC=""
for c in $($DC ps -q redis-replica); do
  if docker exec "$c" sh -c 'redis-cli info replication | tr -d "\r" | grep -q ^role:slave'; then RC="$c"; break; fi
done
[ -n "$RC" ] || { echo "no replica found"; exit 1; }
docker restart "$RC" >/dev/null
sleep 15
RINFO="$(docker exec "$RC" sh -c 'redis-cli info replication | tr -d "\r"')"
RROLE="$(echo "$RINFO" | grep ^role: | head -1)"
RLINK="$(echo "$RINFO" | grep ^master_link_status: | head -1)"
RHOST="$(echo "$RINFO" | grep ^master_host: | head -1)"
echo "restarted replica: $RROLE $RLINK $RHOST"

python3 - "$RESULT" "$MAX_GAP" "$ROLE" "$SADDR" "$RROLE" "$RLINK" <<'PY'
import json, sys
r, max_gap, role = json.loads(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
saddr, rrole, rlink = sys.argv[4], sys.argv[5], sys.argv[6]
checks = {
  "new master elected":                r["master_before"] != r["master_after"],
  f"writes resumed <= {max_gap:.0f}s": r["longest_gap_s"] <= max_gap,
  "old master rejoined as replica":    role.strip() == "role:slave",
  "restarted sentinel keeps new master": saddr == r["master_after"],
  "restarted replica stays attached":  rrole == "role:slave" and rlink == "master_link_status:up",
}
for k, v in checks.items():
    print(("PASS  " if v else "FAIL  ") + k)
print(f"info  acknowledged writes lost: {r['acked_writes_lost']} (Redis replication is asynchronous)")
sys.exit(0 if all(checks.values()) else 1)
PY
