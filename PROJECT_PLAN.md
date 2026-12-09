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

Predecessors are the tasks that must be done first. The critical path is T1 → T3 → T9 → T10 → T15 → T18 → T19 → T21 → T22 → T23.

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
| T13 | Study the radio-layer logs | srsRAN logs | T6, T9 | Notes on PHY, MAC, RLC, PDCP, RRC | Not started |
| T14 | Write start, stop, and test scripts | Bash | T7, T10 | `scripts/start_4g.sh`, `scripts/start_5g.sh`, `scripts/test.sh` | Partly: 4G and 5G start/stop and `measure.sh`; no `test.sh` |
| T15 | Radio parameter experiments (bandwidth, MCS) | Bash, srsRAN configs | T14 | One result file per setting | Not started |
| T16 | Multi-UE experiment | srsUE, GNU Radio, Bash | T14 | Throughput per UE | Not started |
| T17 | Channel noise with GNU Radio (stretch) | GNU Radio | T15, T16 | Results with and without noise | Not started |
| T18 | Analyze results and make tables and graphs | Python, pandas, matplotlib | T15, T16 | `analysis/` scripts and charts | Not started |
| T19 | 4G vs 5G comparison and conclusions | Python, results | T7, T10, T18 | Comparison table (results of this setup, not of 4G vs 5G in general) | Not started |
| T20 | free5GC second core (stretch) | free5GC | T10 | Comparison notes | Not started |
| T21 | Slides, script, and member breakdown | Slides or PDF | T11, T12, T19 | Final slides | Not started |
| T22 | Demo rehearsal and backup recording | Scripts, screen recording | T14, T21 | Tested demo and a recorded backup | Not started |
| T23 | Final pitch | Slides, live demo | T22 | Pitch on 16/17 Dec | Not started |

### Fairness of the 4G vs. 5G results (to fix before T19)

The baselines so far (T7, T10) are not a like-for-like comparison yet. Not done now; to sort out in T15 and T19:

- **Bandwidth:** 4G uses a 10 MHz cell (50 PRB), 5G a 20 MHz cell (106 PRB). 5G's higher throughput comes mainly from this. Compare at the same bandwidth (5G at 10 MHz or 4G at 20 MHz), or per MHz.
- **4G gains:** the 4G UE uses `tx_gain 80` and the eNB `tx_gain 80` / `rx_gain 40` with ZMQ. 4G may be distorted the same way the 5G uplink was (`docs/5g_uplink_gain.md`). Check with a gain sweep.
- **4G uplink modulation:** 64-QAM is off in `config/4g/sib.conf` (16-QAM maximum), so the 4G uplink is capped.
- **Core:** 4G uses srsEPC, 5G uses Open5GS. Running 4G on Open5GS would remove this difference.
- **5G downlink retransmits:** ~1000 per run are `ogstun` queue drops, not radio errors (`docs/5g_uplink_gain.md`). Use a bigger queue for comparison runs or state it next to the results.
- **Latency:** ~30 ms on both is set by ZMQ and srsUE, not by 4G or 5G. Do not present it as a 4G vs. 5G difference.
- **Coverage:** only TCP and ping so far; no UDP (jitter, loss) or CPU use, and only one 5G run.

## Repository layout

```
.
├── README.md            How to set up and run on a Linux PC
├── PROJECT_PLAN.md      This file
├── config/
│   ├── versions.env     Pinned versions of all tools
│   ├── 4g/              srsEPC, eNB, and UE configs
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

## Ideas for creativity

Two tiers. Do tier 1 first, after the critical path is safe. Tier 2 is only for spare time.

### Tier 1: do these first

- **Services on the network:** run a web server and a video stream (HTTP or HLS) on the core side (`10.45.0.1` on 5G), and use them from the UE namespace (`ue1`). Measure page-load and video start-up time on 4G and 5G. Video playing through our network is the clearest demo for the audience.
- **QoS cap:** set the subscriber's session bandwidth limit (AMBR) in Open5GS, for example 10 Mbps, and show iperf3 and the video stopping at that limit.
- **CU/DU split:** run the gNB as separate CU and DU programs (`srscu` and `srsdu`) connected over F1. Capture F1AP and measure what the split costs. This makes it a virtual RAN, not just srsRAN on one PC.
- **4G on Open5GS:** connect the eNB to the Open5GS MME instead of srsEPC. Both generations then share one core, which makes the 4G vs. 5G comparison fairer (T19).
- **Failure lab:** break one setting on purpose, such as a wrong key, wrong OPc, unknown IMSI, or wrong network ID, and show the reject message in Wireshark.
- **Automatic call flow:** a Python script turns a capture into a labeled timeline of the attach or registration steps.
- **Traffic profiles:** compare ping with steady UDP traffic at a fixed bitrate, which is closer to video or voice.
- **Live log view:** a terminal layout that shows eNB or gNB logs and the metrics table during the demo.
- **One-command demo:** a single script starts the core, cell, and UE, then runs the test.

### Tier 2: if there is time

- **Throughput vs. load curve:** plot latency as the number of UEs grows, to find the saturation point. Needs multi-UE (T16).
- **Live metrics dashboard:** send the gNB metrics as JSON to Grafana, so MCS, SINR, and throughput update on screen during the demo.
- **Adjustable channel:** put GNU Radio between the UE and the gNB and add noise with a slider; the SINR and MCS drop and the video stalls (T17).
- **Edge vs. cloud:** add delay with `tc netem` to emulate a distant UPF, and compare ping and page-load time with a nearby one.
- **CPU cost of the virtual RAN:** measure gNB CPU use against throughput, with and without pinning it to fixed cores.
- **Idle mode and wake-up:** lower `inactivity_timer`, let the UE go idle, and measure the slower first ping when it reconnects.
- **Containers:** run the core, gNB, and UE with Docker Compose, started with one command.
- **Slices or data networks:** two DNNs or slices (SST) with different QoS. srsUE support is limited, so test it first.
- **Open RAN RIC:** connect a near-RT RIC (FlexRIC) to the gNB over E2 and read its KPM metrics. High risk this late.
