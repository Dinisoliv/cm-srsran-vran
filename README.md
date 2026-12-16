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

**No Open5GS package (Ubuntu 26.04):** neither the Open5GS PPA nor the MongoDB repository has packages for 26.04 yet. Run the core in Docker instead of the two steps above; everything else stays the same.

```bash
./scripts/install_open5gs_docker.sh    # T4: builds an Ubuntu 24.04 image with the same PPA, starts MongoDB and Open5GS
./scripts/configure_open5gs_docker.sh  # T8: same PLMN, TAC, and SIM as configure_open5gs.sh (re-runnable)
```

The containers ([docker/compose.yaml](docker/compose.yaml)) use the host network, so the addresses below, `ogstun`, and the log files in `/var/log/open5gs/` are the same as natively. They restart with Docker, like system services. Stop the core with `docker compose -f docker/compose.yaml down`; `docker logs open5gs-amf` shows a function's console. Use either the native or the Docker core on a PC, not both.

[config/5g/](config/5g/) holds the Open5GS files we change (AMF and NRF: PLMN and TAC) and the subscriber, which is the same SIM as the 4G UE. Open5GS's own 4G core (MME, SGW, HSS, PCRF; config in `config/4g/mme.yaml`) runs too, but 4G only uses it with `CORE=open5gs` (below); by default 4G uses srsEPC. The core listens for the gNB on `127.0.0.5` (NGAP, AMF) and `127.0.0.7` (GTP-U, UPF); UEs get IPs from `10.45.0.0/16`, gateway `10.45.0.1`. Logs: `/var/log/open5gs/*.log`.

### Fedora

Open5GS and MongoDB have no Fedora packages, so the 5G core runs in Docker; srsRAN builds from source as on Ubuntu. Not yet tested end to end (Fedora 42).

```bash
sudo dnf install docker-compose               # the `docker compose` command (Fedora's Docker is moby-engine)
sudo systemctl enable --now docker
sudo usermod -aG docker $USER                 # then log out and back in: the scripts run docker without sudo

./scripts/setup.sh                            # T1: the dnf branch
./scripts/build_srsran4g.sh                   # T2
./scripts/build_srsran_project.sh             # T3
echo MONGO_TAG=7.0 > docker/.env             # Linux 6.19+ only (`uname -r`): MongoDB 8 will not start there
./scripts/install_open5gs_docker.sh           # T4, instead of install_open5gs.sh
./scripts/configure_open5gs_docker.sh         # T8, instead of configure_open5gs.sh
```

- SELinux stays enforcing: the `:z` on the mounts in [docker/compose.yaml](docker/compose.yaml) lets the containers read them.
- srsRAN 4G builds with Fedora's mbedtls 3. The many `-Wtemplate-id-cdtor` warnings from GCC are harmless.
- The libraries install to `/usr/local/lib64`, which Fedora's loader does not search; the build scripts add it in `/etc/ld.so.conf.d/usr-local-lib64.conf`. Without it: `srsenb: error while loading shared libraries: libsrsran_rf.so.0`.
- S1AP and NGAP use SCTP. If the eNB or gNB cannot reach the core, check that the module loads (`sudo modprobe sctp`) and is not blacklisted in `/etc/modprobe.d/`.
- If ping or iperf3 from the UE gets no answer, check firewalld (`sudo firewall-cmd --list-all`).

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

**4G on the Open5GS core instead of srsEPC:** `CORE=open5gs ./scripts/start_4g.sh` connects the eNB to Open5GS's own 4G core (MME, SGW, HSS), so 4G and 5G share one core. The UE then gets a `10.45.0.x` address; measure with `SERVER_IP=10.45.0.1 ./scripts/measure.sh 4g_open5gs`. Re-run `configure_open5gs.sh` (or the Docker install and configure scripts) once first. See [docs/4g_open5gs.md](docs/4g_open5gs.md).

[docs/4g_attach.md](docs/4g_attach.md) walks through a captured attach message by message (radio side and core side), with the captures in `captures/4g/` and how to open them in Wireshark.

**First run is slow.** srsRAN times FFT algorithms on a new machine and saves the result in `/root/.srsran_fftwisdom` only on a clean stop. On the arm64 VM this took about 20 minutes per program; after that, start to attach takes about 8 seconds. Run the first time with `ATTACH_TIMEOUT=3600 ./scripts/start_4g.sh`, then stop with `stop_4g.sh` (not `kill -9`), and repeat once if the eNB still stalls at startup.

## Running 5G SA (Open5GS + srsRAN Project gNB + srsUE over ZMQ)

Open5GS runs all the time as system services (`install_open5gs.sh`, `configure_open5gs.sh`). Stop 4G first: both use ZMQ ports 2000/2001 and namespace `ue1`.

```bash
./scripts/start_5g.sh                      # prints "PDU Session Establishment successful. IP: 10.45.0.2"
sudo ip netns exec ue1 ping 10.45.0.1      # UE -> UPF, through the radio link
./scripts/stop_5g.sh
```

Configs are in [config/5g/](config/5g/): `gnb.yaml` is srsRAN's srsUE example with ZMQ instead of a USRP (band 3 FDD, 20 MHz, 15 kHz subcarriers, PLMN 001/01, TAC 7), and `ue.conf` runs srsUE in 5G SA mode with the same SIM as 4G.

Logs: `/tmp/srsran-5g/*.out` (console), `/tmp/gnb.log`, `/tmp/ue5g.log`, `/var/log/open5gs/*.log`. Captures: `/tmp/gnb_mac.pcap`, `/tmp/gnb_ngap.pcap`.

[docs/5g_registration.md](docs/5g_registration.md) walks through a captured registration message by message (radio side, NGAP, the SBI calls between the core functions, and PFCP), with the captures in `captures/5g/` and how to open them in Wireshark. It ends with a 4G vs. 5G comparison of the two procedures.

[docs/radio_layers.md](docs/radio_layers.md) goes one level down: what PHY, MAC, RLC, PDCP, and SDAP do to a packet, with lines from the 4G and 5G logs (`captures/*/layers/`, made with `./scripts/capture_layer_logs.sh 4g|5g`), and why the ping time is ~30 ms.

### Several UEs in one cell, saturation and priority (T16)

```bash
NUM_UES=6 ./scripts/start_5g_multi_ue.sh    # gNB at 10 MHz, 1-6 srsUEs (netns ue1..ue6, default 2), GNU Radio broker in between
./scripts/measure_multi_ue.sh              # TCP: each UE alone, then all together; results in results/5g_multi_ue/
LABEL=equal ./scripts/saturation_sweep_5g.sh   # UDP 6 Mbit/s per UE, 1..N UEs at once; results in results/5g_saturation/
./scripts/stop_5g.sh
./scripts/qos_priority.sh 1 001010123456780     # give UE1 the highest priority (ARP 1) from its next registration
./scripts/qos_priority.sh off 001010123456780   # back to the default (8)
```

Needs the SIMs (re-run `configure_open5gs.sh`) and srsUE rebuilt with our patch (re-run `build_srsran4g.sh`). [docs/5g_multi_ue.md](docs/5g_multi_ue.md) explains the setup, the srsUE bug the patch fixes, where the cell saturates, what a higher priority changes, and what idle UEs cost.

### Capping a subscriber's rate (T21)

```bash
./scripts/qos_cap.sh 10        # AMBR 10 Mbit/s in Open5GS: signalled to the gNB, but not enforced here
./scripts/qos_cap.sh tc 10     # enforced: tc on ogstun for the UE's IP, each way
./scripts/qos_cap.sh tc off && ./scripts/qos_cap.sh off
```

[docs/5g_qos_cap.md](docs/5g_qos_cap.md) shows the AMBR in the NGAP capture and the results with and without the cap.

### Two network slices (T26)

```bash
./scripts/configure_open5gs.sh   # once: slice 2 (SST 3, DNN iot, 10.46.0.0/16 on ogstun2) and its SIM
./scripts/slices.sh              # ~10 min: UE1 on slice 1, UE2 on slice 2 capped at 5 Mbit/s, measured alone and together
```

[docs/5g_slices.md](docs/5g_slices.md) explains the setup, why srsUE cannot request a slice itself, what the core signals for each slice, and the results.

### Web page and video from the core side (T20)

```bash
./scripts/web_service.sh start                          # 2.1 MB test page and a 30 s HLS video on port 8080
./scripts/measure_web.sh 5g                              # page-load and video start-up time from the UE
./scripts/web_service.sh stop
```

[docs/web_video.md](docs/web_video.md) has the results on 4G and 5G.

### Edge vs. cloud (T25)

```bash
./scripts/edge_cloud.sh 5g                           # T20's page and video with +0, 10, 25, 50, 100 ms of delay
./scripts/edge_cloud.sh 4g                           # the same on 4G (srsEPC): delay on srs_spgw_sgi, server 172.16.0.1
```

[docs/edge_cloud.md](docs/edge_cloud.md): page load goes from 0.52 s (edge) to 2.92 s (+100 ms).

### Failure lab: wrong K, OPc, IMSI or PLMN (T23)

```bash
./scripts/failure_lab.sh            # 5G and 4G, one wrong setting per run, ~11 min (Open5GS running, srsRAN stopped)
./scripts/failure_lab.sh 5g k opc   # some cases only
```

[docs/failures.md](docs/failures.md): which reject each fault gets on 5G and 4G, with labelled captures in `captures/`.

### CU/DU split (T22)

```bash
SPLIT=1 ./scripts/start_5g.sh    # the same cell as srscu (cu.yaml) + srsdu (du.yaml), connected over F1
./scripts/cu_du_split.sh         # ~8 min: ping and TCP with one gnb, then with srscu + srsdu, and the F1AP capture
```

[docs/cu_du_split.md](docs/cu_du_split.md) explains the split, walks through the F1AP messages, and compares the two: the same ping and throughput, and about 12% more CPU.

### free5GC as a second 5G core (T29)

```bash
./scripts/install_free5gc.sh       # once: gtp5g kernel module (signed; Secure Boot asks for a reboot), Go, free5GC v4.3.0
./scripts/start_free5gc.sh         # stops Open5GS, starts free5GC; ./scripts/configure_free5gc.sh once for the SIMs
CORE=free5gc ./scripts/start_5g.sh && CORE=free5gc ./scripts/measure.sh 5g_free5gc
./scripts/stop_5g.sh && ./scripts/stop_free5gc.sh    # starts Open5GS again
```

[docs/t29_free5gc.md](docs/t29_free5gc.md): the same ping and throughput as Open5GS, a slower registration (465 vs 323 ms), and the same voice jitter next to TCP without `ogstun`'s queue.

### The gNB's RLC queue and the jitter next to TCP

```bash
./scripts/rlc_queue.sh     # ~30 min: 5QI 9 RLC queue at 6.2 MB (srsRAN's default), 1 MB, 256 KB, 64 KB
```

[docs/rlc_queue.md](docs/rlc_queue.md): the voice jitter next to a TCP download comes from the gNB's RLC queue. At 256 KB, ping during a download drops from 461 to 25 ms and voice jitter from 27.7 to 3.8 ms, with the same TCP throughput.

`RLC_QUEUE=256k ./scripts/start_5g.sh` (also `start_5g_multi_ue.sh`, `start_5g_noise.sh`, `SPLIT=1`) starts the cell with a 256 KB queue ([config/5g/qos_rlc256k.yaml](config/5g/qos_rlc256k.yaml)); the default stays srsRAN's 6.2 MB, which all 5G results use except the two 256 KB runs named in the doc. Same throughput either way; delay and jitter under load differ.

### Voice in its own QoS flow (T34)

```bash
./scripts/voice_qos.sh on      # downlink UDP from port 5203 (measure.sh mix voice) in a 5QI 1 flow (needs build_srsran4g.sh for the srsUE patch)
./scripts/voice_qos.sh off
```

[docs/t34_voice_qos.md](docs/t34_voice_qos.md): voice jitter next to a TCP download drops from 28.4 to 1.3 ms.

## Demo and quick test (T14)

```bash
./scripts/demo.sh            # 5G; also: demo.sh 4g, demo.sh multi (2 UEs)
./scripts/demo.sh 5g --internet   # T33: the UEs can also open real web pages
./scripts/demo.sh pitch      # T32: the pitch demo (voice QoS, live noise, slices, wrong key), see docs/t32_demo.md
./scripts/demo.sh stop       # closes the layout and stops the network
./scripts/test.sh            # start, ping, 5 s iperf3 each way, stop: PASS/FAIL for 4G and 5G (~2 min)
```

`demo.sh` starts the network, then opens a tmux layout: the cell's console on top (the gNB's or eNB's per-UE metrics: MCS, SINR or CQI, throughput, one row per second), the UE console, the core's log (AMF and SMF, or srsEPC), and a shell inside each UE that is already pinging the core. Ctrl-C in that shell stops the ping and leaves a prompt for `iperf3 -c 10.45.0.1 -p 5201 -R` (each UE has its own iperf3 server already running, UE2 on port 5202), and the gNB metrics show the throughput live. Ctrl-b then an arrow moves between panes (or click), Ctrl-b z zooms one, Ctrl-b d leaves it running (`tmux attach -t demo` to come back).

With `--internet` (any mode), [`internet.sh`](docs/t33_internet.md) gives the UEs a default route, DNS and NAT through the host's own connection, and the UE shells suggest `curl -sI https://example.com`. `internet.sh on|off|status` does the same by hand after any start script; the stop scripts remove it. Measurements stay on the local server.

`test.sh 4g 5g multi` checks any of the three; it exits non-zero if one fails. The 2-UE setup sometimes fails to register (1 start in 5 on the Mac VM: neither UE gets through random access); `demo.sh stop` and start again.

## Always-on network (T35)

```bash
./scripts/network.sh up        # 2 UEs on 2 slices, Internet, voice QoS, iperf3 servers, kept up by a watchdog
./scripts/network.sh status
./scripts/network.sh down
./scripts/network.sh install   # optional: a systemd service that starts it at boot
./scripts/soak.sh 8            # 8-hour soak test: ping, Internet and downloads per UE, watchdog restarts
```

[docs/t35_always_on.md](docs/t35_always_on.md): what runs, the watchdog, how to test recovery, the soak test.

## Measuring (ping, iperf3 TCP and UDP, CPU)

With the network up (direct, not `VIA_GNURADIO`):

```bash
./scripts/measure.sh 4g                    # ~11 min: ping, TCP, fixed-rate UDP, UDP next to TCP, CPU
TESTS="ping tcp" ./scripts/measure.sh 4g   # ~3 min: only the T7/T10 baseline (100 pings, 3 × 20 s TCP each way)
```

Results go to `results/4g/<timestamp>/`: the raw iperf3 JSON and `ping.txt`, `meta.txt` (machine, CPU, power profile, versions), and `summary.csv` (one row per test, run and metric). Downlink is core → UE (`iperf3 -R`). The tests (T18 added the last three):

- `ping`: RTT and loss.
- `tcp`: throughput and retransmits each way.
- `udp`: UDP at fixed rates (`UDP_RATES`, default `5M 15M 30M`) each way: received rate, jitter, loss.
- `mix`: a voice-like (64 kbit/s, 160 B packets) and a video-like (`MIX_VIDEO_RATE`, default 5 Mbit/s) UDP downlink stream, first alone and then next to a TCP download: jitter and loss of the stream, throughput of the TCP flow.
- CPU: around every iperf3 run, the machine's CPU use and that of each RAN, UE and core process (`cpu_*_pct`, 100 = one core).

Settings: `TESTS`, `DURATION`, `REPS`, `PING_COUNT`, `UDP_RATES`, `UDP_DURATION`, `MIX_VIDEO_RATE`; for 5G also `SERVER_IP=10.45.0.1`. Results: [docs/t18_udp_cpu_services.md](docs/t18_udp_cpu_services.md).

Numbers depend on the machine (the ZMQ radio is CPU-bound), so compare runs from the same machine only; `meta.txt` says which.

Radio parameter experiments (T15): `./scripts/t15_experiments.sh` (~30 min, `--list` shows the runs) starts 4G and 5G with different bandwidths, MCS caps, and 64-QAM uplink on 4G, measures each, and writes `results/t15/<timestamp>/summary.csv`. Results: [docs/t15_radio_experiments.md](docs/t15_radio_experiments.md).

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

### Channel noise (T17)

[gnuradio/noise_channel.grc](gnuradio/noise_channel.grc) adds white Gaussian noise to the 5G link (10 MHz cell), separately for downlink and uplink, and can change it while the network runs.

```bash
./scripts/start_5g_noise.sh                # 5G through the noise channel, no noise yet
./scripts/noise.sh dl -25                  # downlink noise in dB full scale; `noise.sh` alone shows the SNR
./scripts/stop_5g.sh
./scripts/noise_sweep_5g.sh                # DL and UL noise sweeps, ~8 min: results/t17_noise/<timestamp>/
```

[docs/t17_channel_noise.md](docs/t17_channel_noise.md) explains the setup and the results: link adaptation down to 0 dB SNR on the uplink, the downlink limited by srsUE's CQI, and why only the gNB's metrics are valid under noise.

## Versions

Everyone builds the versions pinned in [config/versions.env](config/versions.env). Change them only as a team.
