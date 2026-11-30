# Redis HA with Sentinel — GreenNode sample

Run a highly available Redis (1 master, N replicas, 3 Sentinels) and prove the failover works,
in three commands. Runs on any machine with Docker, including a GreenNode vServer.

[![CI](https://github.com/GreenNode-Samples/sample-redis-ha-sentinel/actions/workflows/ci.yml/badge.svg)](https://github.com/GreenNode-Samples/sample-redis-ha-sentinel/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## Quick start

```bash
git clone https://github.com/GreenNode-Samples/sample-redis-ha-sentinel && cd sample-redis-ha-sentinel
cp example.env .env            # then set REDIS_PASSWORD in .env
docker compose up -d --wait    # master + 2 replicas + 3 sentinels
./test.sh                      # kills the master while a client writes, checks recovery
```

Expected output of `./test.sh`:

```
PASS  new master elected
PASS  writes resumed <= 30s
PASS  old master rejoined as replica
PASS  restarted sentinel keeps new master
PASS  restarted replica stays attached
info  acknowledged writes lost: <n> (Redis replication is asynchronous)
```

Measured in CI (GitHub-hosted runner, 2026-11-30, two runs): longest write gap 5.9 s and 6.6 s, 0 acknowledged writes lost.

Also verified on a GreenNode vServer (Ubuntu 24.04, 2026-11-30), cloned from this repository and run with the quick start above: all five checks passed, 0 acknowledged writes lost.
Sentinel `down-after-milliseconds` is 5000, so the gap is dominated by failure detection.

## Scale

```bash
docker compose up -d --scale redis-replica=4     # more replicas
```

Three Sentinels with quorum 2 tolerate one Sentinel failure. To run more Sentinels, copy a `sentinel-N`
service in `docker-compose.yml` and keep the quorum above half of the Sentinel count.

## Notes

- A replica container restarted after a failover comes back with `--replicaof redis-master`, which is now itself a replica,
  so it attaches to the cluster in a chain (`master_link_status:up`, `master_host:redis-master`) instead of to the current master.
  Data still flows; Sentinel does not re-point it. Production setups should render the replica's `replicaof` from Sentinel.
- Sentinel state lives in the `sentinel-N-data` volumes. `docker compose down -v` resets it.

## Connect your application

Use a Sentinel-aware client and ask Sentinel for the master named `mymaster`; do not hard-code the master address.

```python
from redis.sentinel import Sentinel
s = Sentinel([("sentinel-1", 26379), ("sentinel-2", 26379), ("sentinel-3", 26379)])
r = s.master_for("mymaster", password="<REDIS_PASSWORD>")
```

From outside the Compose network, publish the Sentinel ports and use the host addresses instead of `sentinel-N`.

## Versions and keeping up with changes

- All image versions are variables in `example.env` (`REDIS_IMAGE`, `PYTHON_IMAGE`). Upgrade by changing one line.
- CI runs the failover test on every push and **weekly**, so a breaking change in an upstream image shows up as a red build.
- Nothing in this sample depends on GreenNode-specific IDs, flavors, images or endpoints.

## Running on GreenNode vServer

Install Docker on the VM and follow the quick start. Notes for production-style use across several VMs:

- Open the ports between nodes in the security group: Redis `6379`, Sentinel `26379`.
- Multicast is not available between VMs, so failover address handoff via VRRP/keepalived needs unicast peers. Sentinel-aware clients avoid this need.
- Redis replication is asynchronous: writes acknowledged just before a master failure can be lost.

## Layout

| File | Purpose |
|---|---|
| `docker-compose.yml` | The whole topology |
| `example.env` | Password and version variables |
| `test.sh` | Failover test (PASS/FAIL) |
| `tester/failover_test.py` | Write client used by the test |
| `.github/workflows/ci.yml` | Runs the test on push and weekly |

## License

MIT — see [LICENSE](LICENSE).
