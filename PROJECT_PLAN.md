# 5G / 4G Virtual RAN with srsRAN

Mobile Communications (Comunicações Móveis), Univ. Aveiro, 2026/27. Group project, worth 15% of the grade.

## Goal

Build a working virtual 4G and 5G network on Linux PCs, with no radio hardware. Use ZeroMQ (ZMQ) to replace the radio. Analyze the protocols with Wireshark and measure performance. Present the result in a 15-minute pitch with a live demo on 16/17 Dec 2026.

Scope: the course requires 4G with ZMQ, and suggests Open5GS or free5GC as an extra. The 5G part and the experiments are our additions.

## Key dates

| Date | Event |
|---|---|
| 9/10 Dec 2026 | Project work session with the teachers |
| 16/17 Dec 2026 | Final pitch (about 15 min per group) |

## Network architecture

```
[UE: srsUE] --ZMQ (virtual radio)--> [eNB (4G) / gNB (5G): srsRAN] --S1AP / NGAP--> [Core: srsEPC or Open5GS]
                                                                   --GTP-U (user data)--> [Core] --> Test server / internet
```

| Block | Role | Software |
|---|---|---|
| UE | Phone with SIM identity (IMSI, K, OPc) | srsUE (srsRAN 4G) |
| Radio link | Fake air interface | ZeroMQ |
| Cell | Radio protocols (PHY, MAC, RLC, PDCP, RRC) | srsRAN 4G eNB; srsRAN Project gNB |
| Control core (4G) | Attach, identity, session setup | srsEPC (MME and HSS) |
| Control core (5G) | Registration, identity, session setup | Open5GS (AMF, AUSF, UDM) |
| User-plane gateway | Data sessions and IP addresses | srsEPC (SPGW); Open5GS (SMF, UPF) |
| Subscriber database | SIM records | srsEPC user_db.csv; Open5GS MongoDB |
| Analysis | Captures and logs | Wireshark, tcpdump, srsRAN logs |

## Tech stack

| Layer | Tool | Notes |
|---|---|---|
| OS | Any Linux distribution, installed on bare metal | Reference PC runs the final measurements |
| Build | CMake, GCC/G++, make, git | |
| Radio simulation | ZeroMQ (libzmq) | |
| 4G stack | srsRAN 4G (github.com/srsran/srsRAN_4G) | 22.10 may be too old for 5G SA; pick the version in T2 |
| 5G cell | srsRAN Project (github.com/srsran/srsRAN_Project) | Build with `-DENABLE_ZEROMQ=ON` |
| 5G core | Open5GS (github.com/open5gs/open5gs) | Needs MongoDB |
| Database | MongoDB | For Open5GS subscribers |
| Packaging (optional) | Docker and Docker Compose | Only for PCs where the native install fails |
| Analysis | Wireshark, tcpdump | |
| Results | Python 3, pandas, matplotlib | |
| Second core (stretch) | free5GC (Go) | |
| Multi-UE broker and channel noise | GNU Radio (GNU Radio Companion) | Multi-UE (T16); noise is a stretch goal |
| Version control | Git and GitHub | |

## Task list

Predecessors are the tasks that must be done first. The critical path is T1 → T3 → T9 → T10 → T15 → T30 → T31 → T32.

| ID | Task | Tech stack | Predecessors | Deliverable | Status |
|---|---|---|---|---|---|
| T1 | Set up Linux PCs and install dependencies | Native packages per distro (apt, dnf, pacman), a setup script | None | `scripts/setup.sh` detects the distro and installs what is missing | Done (PR #1, apt tested) |
| T2 | Build srsRAN 4G and confirm the version | CMake, GCC, srsRAN 4G | T1 | Binaries; version that works for 4G and 5G | Done (PR #1) |
| T3 | Build srsRAN Project with ZMQ | CMake, GCC, srsRAN Project | T1 | gNB binary with ZMQ | Done (PR #7) |
| T4 | Install Open5GS and MongoDB | Open5GS, MongoDB | T1 | Core running on localhost | Done (PR #8) |
| T5 | Configure srsEPC and one 4G subscriber | srsEPC config, user_db.csv | T2 | Config files in `config/4g/` | Done (PR #2) |
| T6 | Run eNB and UE over ZMQ, get a 4G attach | srsENB, srsUE, ZMQ | T5 | Attach log, IP assigned to the UE | Done (PR #2) |
| T7 | Baseline ping and iperf3 on 4G | iperf3, ping | T6 | Raw results in `results/4g/` | Done (PR #4) |
| T8 | Configure Open5GS subscriber, AMF, and UPF | Open5GS YAML, MongoDB | T4 | Config files in `config/5g/` | Done (PR #8) |
| T9 | Run gNB and UE over ZMQ, get a 5G registration | srsRAN Project gNB, srsUE, ZMQ | T3, T8 | Registration log, PDU session up | Done (PR #10) |
| T10 | Baseline ping and iperf3 on 5G | iperf3, ping | T9 | Raw results in `results/5g/` | Done (PR #10; uplink fix in `docs/5g_uplink_gain.md`) |
| T11 | Capture and label the 4G attach | Wireshark, tcpdump | T6 | Capture file and annotated screenshots | Done (PR #5) |
| T12 | Capture and label the 5G registration | Wireshark, tcpdump | T9 | Capture file and annotated screenshots | Done (`docs/5g_registration.md`) |
| T13 | Study the radio-layer logs | srsRAN logs | T6, T9 | Notes on PHY, MAC, RLC, PDCP, RRC | Done (`docs/radio_layers.md`) |
| T14 | Write start, stop, test, and demo scripts | Bash, tmux | T7, T10 | `scripts/start_4g.sh`, `scripts/start_5g.sh`, `scripts/test.sh`; `scripts/demo.sh` starts everything with one command and shows the logs and metrics in a terminal layout | Done: `demo.sh` (tmux layout for 4G, 5G or 2 UEs) and `test.sh` (PASS/FAIL per network) |
| T15 | Radio parameter experiments (bandwidth, MCS), including a matched 4G vs. 5G run: same bandwidth (5G at 10 MHz or 4G at 20 MHz), and 64-QAM uplink on 4G | Bash, srsRAN configs | T14 | One result file per setting, and one 4G and one 5G run with matched settings | Done (`docs/t15_radio_experiments.md`) |
| T16 | Multi-UE experiment and load characterization | srsUE, GNU Radio, Bash | T14 | Throughput per UE; throughput and latency as the number of UEs grows, up to the saturation point | Done (`docs/5g_multi_ue.md`): 1-6 UEs; DL saturates between 4 and 5 UEs at ~29 Mbit/s (6 Mbit/s UDP each), ping 16 ms → 1.1 s; a UE with ARP priority 1 (`qos_priority.sh`) keeps its rate and 16 ms with 5 UEs, and with 6 if the others are at ARP 15; idle UEs cost only CPU |
| T17 | Channel noise with GNU Radio (stretch) | GNU Radio | T15, T16 | Results with and without noise | Done (`docs/t17_channel_noise.md`: manual and scripted sweeps, 5G 10 MHz; 4G too slow through GNU Radio) |
| T18 | Extend `measure.sh`: UDP at a fixed rate (jitter, loss), CPU use, and a comparison of service types over UDP and TCP (for example a UDP voice or video stream against a TCP download) | Bash, iperf3 | T14 | New columns in `summary.csv` | Done (`docs/t18_udp_cpu_services.md`) |
| T19 | 4G on the Open5GS core instead of srsEPC | Open5GS (MME, SGW, HSS), srsENB | T4, T6 | `config/4g/` for Open5GS, 4G baseline on that core | Done on the Docker core (`docs/4g_open5gs.md`); native `configure_open5gs.sh` runs on Ubuntu 24.04 (Lima VM, 11 Dec, used by T26), but 4G on the native core not yet tested |
| T20 | Web page and video service on the core side; page-load and video start-up time on 4G and 5G | Python http.server or nginx, ffmpeg | T10 | Results and a demo service | Done (`docs/web_video.md`: `web_service.sh`, `measure_web.sh`) |
| T21 | QoS cap: subscriber AMBR in Open5GS, for example 10 Mbps (check it is enforced; otherwise `tc` on `ogstun`) | Open5GS, MongoDB | T8 | iperf3 with and without the cap | Done (`docs/5g_qos_cap.md`: AMBR is signalled but not enforced; `tc` on `ogstun` enforces it) |
| T22 | CU/DU split: `srscu` and `srsdu` connected over F1 | srsRAN Project | T9 | Config, F1AP capture, baseline vs. the single gNB | Done (`docs/cu_du_split.md`: `cu.yaml`/`du.yaml`, `SPLIT=1 start_5g.sh`, `cu_du_split.sh`; same ping and throughput as one gNB, ~12% more CPU; CU-CP/CU-UP (E1) split not tested) |
| T23 | Failure lab: wrong K, OPc, IMSI, or PLMN | Open5GS, Wireshark | T11, T12 | Reject messages, captured and labelled | Done (`docs/failures.md`, `failure_lab.sh`: wrong K/OPc → UE sends MAC failure, then Authentication reject; unknown IMSI → reject #7 (5G) / #8 (4G); foreign SIM → #95 (5G) / #8 (4G); foreign cell PLMN → NG/S1 Setup Failure) |
| T24 | 4G gain sweep (UE `tx_gain`, eNB `tx_gain`/`rx_gain`) | srsRAN 4G, iperf3, Bash | T7 | Sweep results, gains fixed in `config/4g/`, a note in `docs/` | Done (`docs/4g_gain_sweep.md`: gains have no effect on 4G) |
| T25 | Edge vs. cloud: delay on `ogstun` with `tc netem` | tc netem, ping, T20's service | T20 | Latency and page-load time at several delays | Done on 5G (`docs/edge_cloud.md`); 4G and the stalls at +50/+100 ms not done (`edge_cloud.sh 4g` now picks `srs_spgw_sgi` and 172.16.0.1 by itself) |
| T26 | Network slices: two slices (SST) or data networks (DNN) with different QoS (srsUE support is limited; test that first) | Open5GS, gNB config, srsUE | T8, T9 | Two sessions with different QoS, or a note on why srsUE cannot | Done (`docs/5g_slices.md`: two UEs on two slices at once, slice chosen by subscription because srsUE's slice request is rejected; QoS signalled, cap enforced with `tc` on `ogstun2`; native core only) |
| T27 | Live metrics dashboard: gNB metrics (MCS, SINR, throughput) in Grafana during the demo | srsRAN Project's Grafana setup (`docker/`) | T9 | Dashboard running during the demo | Not started |
| T28 | Open RAN near-RT RIC: connect a RIC to the gNB over E2 and read its KPM metrics with an xApp (high risk this late) | O-RAN SC RIC or FlexRIC (Docker), srsRAN Project E2 agent | T9 | RIC and gNB connected over E2, KPM metrics read by an xApp | Not started |
| T29 | free5GC second core (stretch) | free5GC | T10 | Comparison notes | Done (`docs/t29_free5gc.md`: `start_free5gc.sh`, `CORE=free5gc start_5g.sh`; gtp5g patched for kernel 6.19 and signed for Secure Boot; same ping, TCP and UDP as Open5GS; registration 465 vs 323 ms (NRF discovery and OAuth2 per NF); voice jitter next to TCP the same without `ogstun`, so the queue is not in the core; it is the gNB's RLC queue, `docs/rlc_queue.md`, and a 256 KB queue is an option, `RLC_QUEUE=256k`; the default and all results but the three 256 KB runs keep srsRAN's 6.2 MB) |
| T33 | Internet access for the UE (demo only; measurements stay on the local core-side server): IP forwarding, NAT of the UE subnets, a default route and DNS in the `ue1` netns, removed again on stop | iptables/nftables, ip netns | T7, T10 | An optional `--internet` step in the start or demo scripts; a real web page opened from the UE on 4G and 5G | Done (`docs/t33_internet.md`, `internet.sh on|off|status`, `demo.sh --internet`: example.com fetched from the UE on 4G, 5G, 2 UEs and free5GC; stop scripts remove it) |
| T34 | A dedicated 5G QoS flow for voice: 5QI 1 for a voice stream next to a TCP download on the same UE (T18's mix test) | Open5GS PCC rule, srsRAN gNB, srsUE patch | T18, T26 | Voice jitter with and without the flow | Done (`docs/t34_voice_qos.md`, `voice_qos.sh`, `srsran4g_nr_extra_drb.patch`: voice jitter next to TCP 28.4 → 1.3 ms on 5G, video in the default flow unchanged; downlink only) |
| T35 | An always-on 5G network: one command starts 2 UEs on 2 slices with Internet and voice QoS, a watchdog keeps it up, optionally at boot; a soak test over hours | bash, systemd, iperf3, Python | T16, T26, T33, T34 | `network.sh up/down/status`, a systemd unit, `soak.sh` and its summary | Done; overnight soak still to run (`docs/t35_always_on.md`, `network.sh`, `soak.sh`, `config/systemd/srsran-network.service`; 30 min soak on 16 Dec: both UEs reachable 29 of 30 minutes, the missed minute a watchdog restart after a UE killed on purpose, back in ~70 s; settled ping ~47 ms, Internet ~86 ms) |
| T30 | Analyze results and make tables and graphs | Python, pandas, matplotlib | T15, T16, T18, T19 | `analysis/` scripts and charts | Done (`analysis/make_charts.py`: 13 charts for the main slides (one calculated: `t15_5g_potential`, TBS formula in `analysis/tbs.py`), 7 for backup, in `analysis/charts/`) |
| T31 | 4G vs 5G comparison and conclusions | Python, results | T7, T10, T30 | Comparison table (results of this setup, not of 4G vs 5G in general) | Done (`docs/t31_4g_vs_5g.md`: table by data plane, QoS, control plane and compute, with matched-bandwidth rows from T15; 7 conclusions, limits and data caveats) |
| T32 | Slides, script, and member breakdown; demo rehearsal and backup recording; final pitch | Slides or PDF, scripts, screen recording, live demo | T11, T12, T14, T31 | Final slides, a tested demo with a recorded backup, and the pitch on 16/17 Dec | Not started |

## Repository layout

```
.
├── README.md            How to set up and run on a Linux PC
├── PROJECT_PLAN.md      This file
├── config/
│   ├── versions.env     Pinned versions of all tools
│   ├── 4g/              srsEPC, eNB, and UE configs, and the Open5GS MME (CORE=open5gs)
│   └── 5g/              Open5GS, gNB, and UE configs
├── scripts/             Setup, start, stop, and test scripts
├── analysis/            Python scripts for results and charts
├── results/             Raw measurements (4g/, 5g/)
└── docs/                Captures, screenshots, and notes
```

## Setup approach

- **Bare metal first:** install and build everything directly on the reference PC. This avoids container networking and timing issues [Likely].
- **Native install per distro:** package names differ (apt on Debian and Ubuntu, dnf on Fedora, pacman on Arch), so `scripts/setup.sh` must detect the distro first [Certain].
- **Docker optional:** use it only on PCs where the native install fails. Containers need extra privileges for networking and real-time scheduling [Likely].
- **Pin versions:** every tool version lives in `config/versions.env`. Each PC uses the same values.
- **No hard-coded paths or IPs:** use environment variables for interface names, IP ranges, and ZMQ ports.
- **Check before you run:** a `scripts/check.sh` step confirms the tools, versions, and free ports.
- **Same machine for comparisons:** run the 4G and 5G measurements on the reference PC only, so the results are comparable [Likely].
- **Test early:** test the 4G attach on each PC type in the first week, before T9 [Likely].

## Git workflow

- **Shared code only:** the repo holds scripts, configs, analysis code, and docs. Third-party sources (srsRAN, Open5GS) are fetched by the setup script at the pinned versions.
- **Not committed:** build folders, binaries, MongoDB data, large captures (`.pcap`), and real secrets. Use a `.gitignore` for these.
- **Local config files:** each PC keeps its own interface names and ports in local files that Git ignores.
- **Branches:** one branch per task, named after the ID (for example `T9-5g-registration`). Merge through pull requests into `main`.
