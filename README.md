# 5G / 4G Virtual RAN with srsRAN

srsRAN 4G and 5G running over ZeroMQ virtual radios, with Open5GS as the 5G core. See [PROJECT_PLAN.md](PROJECT_PLAN.md) for the plan and task list.

## Setup

### Linux (Ubuntu 24.04 recommended)

Run the scripts directly on your machine:

```bash
./scripts/setup.sh            # T1: dependencies (apt; dnf/pacman branches are untested)
./scripts/build_srsran4g.sh   # T2: srsRAN 4G with ZMQ, version from config/versions.env
./scripts/build_srsran_project.sh   # T3: srsRAN Project 5G gNB with ZMQ (15-30 min), installs `gnb`
```

The 5G UE is `srsue` from srsRAN 4G (T2); srsRAN Project only provides the gNB.

```bash
./scripts/install_open5gs.sh  # T4: MongoDB and the Open5GS 5G core as system services (Ubuntu only)
./scripts/configure_open5gs.sh  # T8: PLMN 001/01, TAC 7, and the UE's SIM in MongoDB (re-runnable)
```

[config/5g/](config/5g/) holds the Open5GS files we change (AMF and NRF: PLMN and TAC) and the subscriber, which is the same SIM as the 4G UE. Open5GS's own 4G services are stopped, since 4G uses srsEPC. The core listens for the gNB on `127.0.0.5` (NGAP, AMF) and `127.0.0.7` (GTP-U, UPF); UEs get IPs from `10.45.0.0/16`, gateway `10.45.0.1`. Logs: `/var/log/open5gs/*.log`.

### macOS

srsRAN needs Linux, so a Mac runs an Ubuntu 24.04 VM with [Lima](https://lima-vm.io). The repo is mounted inside the VM at the same path.

```bash
brew install lima
# Run from the repo root: creates the VM, mounts this repo writable, opens the desktop window
limactl start --name=srsran vm/srsran.yaml --set '.mounts=[{"location":"'"$PWD"'","writable":true}]'
limactl shell srsran                         # terminal in the VM; then run the Linux steps above
```

Optional: `osacompile -o ~/Applications/"srsRAN VM.app" vm/srsRAN-VM.applescript` builds a launcher app.

The VM is arm64 on Apple Silicon and the Linux laptops are x86, so throughput numbers are not comparable across machines. Run all measurements for a comparison on the same machine.

## Running 4G (srsEPC + srsENB + srsUE over ZMQ)

```bash
./scripts/start_4g.sh                      # prints "Network attach successful. IP: 172.16.0.2"
sudo ip netns exec ue1 ping 172.16.0.1     # UE -> core, through the radio link
./scripts/stop_4g.sh
```

Configs are in [config/4g/](config/4g/): the srsRAN defaults with the ZMQ radio enabled on the eNB and UE, the UE in network namespace `ue1`, and eNB MAC and S1AP captures on. The subscriber is `ue2` in `user_db.csv`, matching the `[usim]` section of `ue.conf`.

Logs go to `/tmp/srsran-4g/*.out` (console) and `/tmp/{epc,enb,ue}.log`; captures to `/tmp/enb_mac.pcap` and `/tmp/enb_s1ap.pcap`.

[docs/4g_attach.md](docs/4g_attach.md) walks through a captured attach message by message (radio side and core side), with the captures in `captures/4g/` and how to open them in Wireshark.

**First run is slow.** srsRAN times FFT algorithms on a new machine and saves the result in `/root/.srsran_fftwisdom` only on a clean stop. On the arm64 VM this took about 20 minutes per program; after that, start to attach takes about 8 seconds. Run the first time with `ATTACH_TIMEOUT=3600 ./scripts/start_4g.sh`, then stop with `stop_4g.sh` (not `kill -9`), and repeat once if the eNB still stalls at startup.

## Running 5G (srsRAN Project gNB + srsUE over ZMQ, Open5GS core)

Needs the gNB (`build_srsran_project.sh`) and Open5GS installed and configured (`install_open5gs.sh`, `configure_open5gs.sh`). Open5GS runs as system services; the scripts only start and stop the RAN.

```bash
./scripts/start_5g.sh                      # prints "PDU Session Establishment successful. IP: 10.45.0.x"
sudo ip netns exec ue1 ping 10.45.0.1      # UE -> UPF gateway (ogstun), through the radio link
./scripts/stop_5g.sh
```

Configs are in [config/5g/](config/5g/): `gnb_zmq.yml` (one FDD cell, band n3, 20 MHz = 106 PRB, 15 kHz SCS, AMF at 127.0.0.5) and `ue_zmq.conf` (srsUE in 5G standalone mode, same SIM as 4G, UE in netns `ue1`). They are based on srsRAN Project's `configs/gnb_rf_b210_fdd_srsUE.yml`, with ZMQ instead of a USRP.

Start to PDU session takes about 45 s on the arm64 VM (most of it is the UE's NR cell search). The UE's IP can change between runs (10.45.0.2, .3, ...); tests use the gateway 10.45.0.1. 4G and 5G share the ZMQ ports, so stop one before starting the other.

Logs: `/tmp/srsran-5g/*.out` (console), `/tmp/gnb.log`, `/tmp/ue5g.log`, `/var/log/open5gs/*.log`. Captures: `/tmp/gnb_mac.pcap`, `/tmp/gnb_ngap.pcap`.

## Measuring (ping and iperf3)

With the network up (direct, not `VIA_GNURADIO`):

```bash
./scripts/measure.sh 4g      # ~3 min: 100 pings, then 3 × 20 s TCP downlink and uplink
```

Results go to `results/4g/<timestamp>/`: raw `ping.txt` and `iperf_tcp_{dl,ul}_<n>.json`, `meta.txt` (machine, CPU, versions), and `summary.csv`. Downlink is core → UE (`iperf3 -R`). Settings: `DURATION`, `REPS`, `PING_COUNT`; for 5G also `SERVER_IP`.

Numbers depend on the machine (the ZMQ radio is CPU-bound), so compare runs from the same machine only; `meta.txt` says which.

## Watching the radio signal (GNU Radio)

[gnuradio/zmq_broker.grc](gnuradio/zmq_broker.grc) sits in the middle of the ZMQ link, passes the I/Q samples through, and shows the downlink spectrum and waterfall and the uplink spectrum.

```
srsenb ──tcp:2000──► GNU Radio ──tcp:2100──► srsue     (downlink)
srsenb ◄──tcp:2101── GNU Radio ◄──tcp:2001── srsue     (uplink)
```

1. In the desktop, run `gnuradio-companion gnuradio/zmq_broker.grc` and press ▶ (or run the compiled flowgraph: `grcc -o /tmp gnuradio/zmq_broker.grc && python3 /tmp/zmq_broker.py`).
2. In a terminal: `VIA_GNURADIO=1 ./scripts/start_4g.sh`.
3. Stop with `./scripts/stop_4g.sh`, then close the GNU Radio window.

The LTE carrier shows at 2675.5–2684.5 MHz (10 MHz channel, 9 MHz occupied). The ZMQ link always runs at 23.04 Msps, so srsRAN resamples from 11.52 Msps and a mirrored copy appears beyond ±6.4 MHz.

**For viewing only.** With GNU Radio in the middle the link runs slower than real time (ping 32 ms in one run, 400–1200 ms in others, against ~26 ms direct). Take measurements without `VIA_GNURADIO`.

## Versions

Everyone builds the versions pinned in [config/versions.env](config/versions.env). Change them only as a team.
