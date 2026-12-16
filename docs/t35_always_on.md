# The always-on 5G network (T35)

The experiments and the pitch demo start the network, measure something and stop it again. T35 is the project run
as a network: one command starts a 5G network with the features we built on at once, it stays up in the background,
and a watchdog brings back whatever fails. A soak test runs it for hours and records how it held up.

## What runs

| Part | What | From |
|---|---|---|
| Core | Open5GS (NRF, AMF, SMF, UPF, AUSF, UDM, UDR, …) as system services, enabled at boot with `Restart=always` | T5, unchanged |
| Cell | srsRAN Project gNB, band 3 FDD, 10 MHz, over ZMQ through the GNU Radio broker | T16 |
| UE1 | srsUE in netns `ue1`, slice 1 (SST 1, DNN `internet`, 10.45.0.0/16); downlink UDP from port 5203 in its own 5QI 1 flow (voice) | T26, T34 |
| UE2 | srsUE in netns `ue2`, slice-2 SIM (SST 3, SD 000001, DNN `iot`, 10.46.0.0/16), capped at 5 Mbit/s each way on `ogstun2` | T26 |
| Internet | Default route and DNS in both UE namespaces, NAT through the host | T33 |
| Servers | iperf3 on 10.45.0.1:5201 (UE1), :5203 and :5204 (voice tests), 10.46.0.1:5202 (UE2) | T7 |
| Watchdog | Checks every 10 s and restarts what failed; logs every event | T35 |

## Running it

```bash
./scripts/network.sh up        # starts it in the background and waits until both UEs are up (up to ~3 min)
./scripts/network.sh status    # running since, RAN restarts, each UE's address, slice and ping, Internet, last events
./scripts/network.sh down      # stops it and removes everything it added (caps, Internet, QoS rule, iperf3)
```

`status` looks like this (an example of the format, not a recorded run):

```
Always-on network: running since 2026-12-16T19:02:11, manual, supervisor pid 41234
RAN restarts by the watchdog: 0 (RAN up since 2026-12-16T19:02:40)
  UE1  10.45.0.2   slice 1 (SST 1, DNN internet)          gateway ping 31.2 ms
  UE2  10.46.0.2   slice 2 (SST 3, DNN iot, 5 Mbit/s)     gateway ping 33.0 ms
  Internet: google.com answers from UE1
  Voice QoS: IMSI 001010123456780: 5QI 1, GBR 128 kbit/s, flows: DL permit out udp from any 5203 to assigned
```

While it runs, use it like any network:

```bash
sudo ip netns exec ue1 curl -sI https://example.com                 # a web page from UE1
sudo ip netns exec ue2 iperf3 -c 10.46.0.1 -p 5202 -R -t 10          # UE2's download, capped at 5 Mbit/s
sudo ip netns exec ue1 iperf3 -c 10.45.0.1 -p 5201 -R -t 10          # UE1's download, the rest of the cell
```

### At boot (systemd)

```bash
./scripts/network.sh install     # installs and enables srsran-network.service (config/systemd/)
sudo reboot                      # or ./scripts/network.sh up to start it now
systemctl status srsran-network
./scripts/network.sh uninstall   # stops it and removes the service
```

With the service installed, `up` and `down` start and stop the service. systemd restarts the supervisor itself if
it crashes (`Restart=on-failure`), after it kills whatever RAN processes the crashed one left behind.

## The watchdog

`network.sh run` is one process, run as root (by `up` in the background, or by systemd). It brings the network up,
then loops every `CHECK_S` seconds (10):

| Check | If it fails |
|---|---|
| Each Open5GS unit (or container) is active | Restarted at once (`RESTART_CORE`) |
| Each iperf3 server is alive | Restarted at once (`RESTART_IPERF`) |
| gNB, GNU Radio broker and both srsUEs are running | Counted; after `FAILS_BEFORE_RESTART` (3) failed rounds in a row, the RAN is restarted (`RESTART_RAN`) |
| UE1 pings 10.45.0.1 and UE2 pings 10.46.0.1 (3 pings each) | Same |

A RAN restart stops the gNB, broker and UEs (`stop_5g.sh`), starts them again with the slice-2 SIM
(`start_5g_multi_ue.sh`), checks that UE2 got a slice-2 address, then turns Internet and the slice-2 cap back on.
The core keeps running. The whole RAN restarts together because over ZMQ the gNB, broker and UEs exchange samples in
lockstep: a UE restarted alone leaves the broker waiting on the old one (we saw this in the failure lab). A restart
that fails is logged as `RAN_FAIL` and tried again 3 rounds later; the loop never gives up.

Every event goes to `/var/log/srsran-network/events.log`, one line each, and a `HEARTBEAT` with both UEs' ping goes
there once a minute (example of the format):

```
2026-12-16T19:02:11 START voice QoS, RAN with 2 UEs on 2 slices, Internet, slice-2 cap 5 Mbit/s, iperf3 servers
2026-12-16T19:02:40 UP ue1=10.45.0.2 ue2=10.46.0.2
2026-12-16T19:02:41 HEARTBEAT ue1=31ms ue2=33ms
2026-12-16T19:10:05 CHECK_FAIL 1 of 2 srsue running (1/3)
2026-12-16T19:10:16 CHECK_FAIL 1 of 2 srsue running (2/3)
2026-12-16T19:10:27 CHECK_FAIL 1 of 2 srsue running (3/3)
2026-12-16T19:10:27 RESTART_RAN 1 of 2 srsue running
2026-12-16T19:11:01 RAN_UP ue1=10.45.0.2 ue2=10.46.0.2
```

Other logs: `/var/log/srsran-network/run.log` (the supervisor's console), `ran_start.log` (the start and stop
scripts' output), and `/tmp/srsran-5g/` (the gNB's per-UE metrics and each UE's console, as with the start scripts).

The gNB's inactivity timer is 7200 s (`gnb_multi_ue.yaml`). The watchdog's pings keep both UEs active, so they are
never released for being idle.

### Testing that it recovers

With the network up, break one part and follow the events:

```bash
sudo tail -f /var/log/srsran-network/events.log     # in a second terminal
sudo pkill -x srsue -n                               # one UE crashes
sudo pkill -x gnb                                    # the cell crashes
sudo pkill -f '[m]ulti_ue_broker[.]py'               # the radio link (GNU Radio) crashes
sudo systemctl stop open5gs-amfd                     # the AMF stops: restarted at once, then the RAN reconnects
```

Each should show `CHECK_FAIL` ×3, `RESTART_RAN` and `RAN_UP` within about a minute (AMF: `RESTART_CORE` first), and
`status` should show both UEs pinging again.

## Soak test

```bash
./scripts/network.sh up
./scripts/soak.sh 8                 # 8 hours in the background; SOAK_MINUTES=5 ./scripts/soak.sh for a short check
tail -f results/always_on/<timestamp>/soak.log
./scripts/soak.sh stop              # end it early; the summary is still written
```

Every minute each UE pings its gateway (10 pings) and google.com (3 pings); every 10 minutes (`IPERF_EVERY_MIN`)
each UE in turn downloads for 10 s from its iperf3 server. Results in `results/always_on/<timestamp>/`:
`samples.csv` (one row per sample; empty fields = failed), the watchdog's `events.log` for that window, `meta.txt`,
and `summary.md` from [`scripts/lib/soak_summary.py`](../scripts/lib/soak_summary.py) (tests:
`python3 -m unittest scripts/lib/test_soak_summary.py`): hours run, RAN restarts, and for each UE the share of
minutes it was reachable, ping average and maximum, loss, Internet reachability, and download mean and minimum.

### Results

Not run yet. The table below is filled in from `summary.md` after the first long run.

| Run | Hours | RAN restarts | UE1 reachable | UE2 reachable | UE1 ping avg (ms) | UE1 download (Mbit/s) | UE2 download (Mbit/s) |
|---|---|---|---|---|---|---|---|
| | | | | | | | |

## Limits

- One cell, two UEs, all simulated on one PC over ZMQ: no radio, no mobility, no real phones.
- Recovery means restarting the RAN: both UEs lose their connection for the ~30 s of a restart, even when only one
  failed.
- The demo and the experiments need the network stopped (`network.sh down`): they start their own, and the
  watchdog would restart anything they stop.
- The voice QoS flow is downlink only (T34); UE2's cap is enforced by tc on `ogstun2`, since Open5GS signals the
  slice's AMBR but does not enforce it (T26).
