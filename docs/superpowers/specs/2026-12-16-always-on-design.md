# T35: an always-on 5G network (design)

## Why

The professor's feedback: the project should not only work for the pitch, it should stand as a real 5G network that
stays up, keeps its UEs connected, and has the features we built, all at once. Today every script starts the network
for one experiment and stops it; nothing restarts a crashed part, the features run in separate modes, and nothing
longer than ~1 minute has been measured.

## Goals

- One command brings up one network with everything on: 2 UEs on 2 slices (UE2 capped), Internet for both UEs,
  UE1's voice in its own 5QI 1 flow, iperf3 servers on the core side.
- It stays up in the background, and a watchdog brings back whatever fails, logging each event.
- Optionally a systemd service, so it starts at boot and is restarted if the supervisor itself dies.
- A soak test that runs it for hours and records uptime, reconnects, ping, loss, throughput and Internet reachability.
- A doc with how to run it and the soak test's results.

## Non-goals

- New radio features (noise, CU/DU split, free5GC): they stay in their own scripts.
- Real UEs or radios.
- Making the demo use it: `demo.sh` stays as it is.

## Anti-goals

- Changing how the existing experiments behave (start scripts, stop scripts, measurements).
- A watchdog that hides failures: every restart is logged and counted.

## Constraints found in the code

- Open5GS's units are already enabled with `Restart=always`: the core is persistent already. The watchdog only
  checks it (and restarts a stopped unit or container).
- The RAN (gNB, GNU Radio broker, srsUEs) is synchronised over ZMQ through the broker: restarting one UE alone leaves
  the broker waiting on the old one (seen in the failure lab). Recovery restarts the whole RAN; the core stays up.
- Everything needs root (netns, tc, iptables). A user's sudo ticket expires, so the supervisor runs as root.
- `stop_5g.sh` also removes Internet access, so the RAN restart re-applies Internet and the slice-2 cap.
- The gNB's inactivity timer is 7200 s; the watchdog's pings keep the UEs active.

## Approaches

1. **One supervisor process (chosen).** `network.sh run` brings the network up, then loops as the watchdog; on
   SIGTERM it tears down. `network.sh up` starts it detached with sudo; a systemd unit runs the same `run`. One code
   path for both, one pidfile, one log.
2. **systemd only, a unit per part** (gNB, broker, UE1, UE2). Native restarts, but the ZMQ ordering (gNB, UEs, then
   broker) and the shared restart of the RAN fight systemd's per-unit restarts, and it would duplicate the start
   scripts in unit files.
3. **A cron job that checks every minute.** Simplest, but slow to react, no clean shutdown, and two copies can race.

## Design

- `scripts/network.sh`
  - `up`: needs nothing else running; starts `run` with sudo in the background, waits until both UEs are up.
  - `run` (foreground; what `up` and systemd use): `voice_qos.sh on`; RAN up (`start_5g_multi_ue.sh` with the
    slice-2 SIM, `internet.sh on`, tc cap on ogstun2); iperf3 servers (10.45.0.1:5201, :5203, :5204,
    10.46.0.1:5202); then the watchdog loop.
  - Watchdog, every `CHECK_S` (10 s): Open5GS units/containers active; gNB, broker and 2 srsUEs running; each UE
    pings its gateway; iperf3 servers alive. A failed check for `FAILS_BEFORE_RESTART` (3) rounds in a row restarts
    the RAN; a dead iperf3 server or core unit is restarted at once. Events and a heartbeat each minute go to
    `/var/log/srsran-network/events.log`; counters to a state file.
  - `down`: stops `run` (its trap tears down: iperf3, tc, `voice_qos.sh off`, `stop_5g.sh`), or tears down directly.
  - `status`: up since, RAN restarts, each UE's IP, slice and ping, Internet, last events.
  - `install` / `uninstall`: the systemd unit `srsran-network.service` (from `config/systemd/`, repo path filled
    in), enabled at boot.
- `scripts/soak.sh [HOURS]` (default 8): as root in the background; every minute each UE pings its gateway (10
  pings) and google.com (3); every `IPERF_EVERY_MIN` (10) minutes a 10 s download per UE. One CSV row per sample in
  `results/always_on/<timestamp>/samples.csv`, plus the watchdog's events for that window. At the end
  `scripts/lib/soak_summary.py` writes `summary.md` (tested with fixtures, like the other lib parsers).
- `docs/t35_always_on.md`: what it is, how to run it, systemd, how to test recovery (kill a UE, the gNB, the broker),
  the soak results; PROJECT_PLAN T35, README.

## Left to the builder

Exact log line formats, CSV columns, timeouts beyond those named above.
