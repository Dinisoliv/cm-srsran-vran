// T36: the "How it is set up" slide that follows each content slide in the deck (build_slides.js, setupSlide).
// Three columns per slide: the configuration files and settings, what we built (scripts, patches, flowgraphs,
// analysis), and what was already part of the tools we used. `run` is the command that reproduces the slide.
// **...** sets a file or setting in bold teal, as in the other slides.
module.exports = {
  network: {
    kicker: "Setup · the whole network",
    title: "How it is set up: install, configure, start",
    config: [
      "**config/versions.env**: the versions of srsRAN 4G, srsRAN Project, Open5GS and free5GC everyone builds",
      "**config/4g/**: enb.conf, rr.conf, sib.conf, epc.conf, ue.conf, user_db.csv",
      "**config/5g/**: gnb.yaml, ue.conf, amf / smf / upf / nrf / nssf.yaml, subscriber.env",
      "**config/free5gc/**: the second 5G core",
      "**config/patches/**: 2 srsUE patches, 2 for free5GC's UPF on new kernels",
    ],
    built: [
      "setup.sh, build_srsran4g.sh, build_srsran_project.sh: dependencies and builds at the pinned versions",
      "install_open5gs.sh (or _docker.sh), configure_open5gs.sh: our YAMLs into /etc/open5gs, the SIMs into MongoDB",
      "start_4g.sh, start_5g.sh, stop_*.sh: checks, a network namespace per UE, ports, logs",
      "measure.sh: ping, iperf3, CPU, and a meta.txt for every run",
    ],
    tools: [
      "srsRAN 4G 23.11: srsUE, srsENB, srsEPC",
      "srsRAN Project 25.10: gnb, srscu, srsdu, built with ZeroMQ",
      "Open5GS 2.8.0 with MongoDB; free5GC 4.3.0",
      "The ZeroMQ radio driver, iperf3, Linux network namespaces",
    ],
    run: "./scripts/setup.sh; ./scripts/build_srsran_project.sh; ./scripts/configure_open5gs.sh; ./scripts/start_5g.sh",
  },
  reproducibility: {
    kicker: "Setup · reproducibility",
    title: "How it is set up: the same scripts on four PCs",
    config: [
      "**config/versions.env**: exact tags and commits, used by the build scripts",
      "**docker/compose.yaml**: MongoDB and Open5GS in containers (no packages on Ubuntu 26.04)",
      "**vm/srsran.yaml**: the Lima VM for the Mac (Ubuntu 24.04)",
      "**config/4g/**: the same 4G cell (10 MHz, MCS 28) on every PC",
    ],
    built: [
      "One script per step: setup, build, start, measure",
      "measure.sh writes meta.txt: PC, kernel, CPU model, versions, power profile",
      "install_open5gs_docker.sh, configure_open5gs_docker.sh",
      "results/<label>/<time>/: the raw iperf3 and ping output of every run",
    ],
    tools: [
      "Docker with compose; Lima on Apple's Virtualization.framework",
      "Ubuntu and Fedora packages",
      "powerprofilesctl / tuned-adm: the CPU profile we record",
    ],
    run: "./scripts/start_4g.sh && ./scripts/measure.sh 4g",
  },
  signalling: {
    kicker: "Setup · signalling",
    title: "How it is set up: captures and the failure lab",
    config: [
      "**config/5g/subscriber.env**, **config/4g/user_db.csv**: IMSI, K and OPc of the SIMs",
      "**ue.conf** [usim]: the same keys on the UE side",
      "PLMN 001/01, TAC 7 in gnb.yaml, enb.conf, amf.yaml, mme.yaml",
      "**[pcap]** in enb.conf and ue.conf: radio-side captures",
    ],
    built: [
      "tcpdump on the loopback (SCTP, GTP-U, HTTP/2) for the core side",
      "failure_lab.sh: one broken setting per case (k, opc, imsi, plmn-ue, plmn-cell), captures and a verdict",
      "docs/4g_attach.md, 5g_registration.md, failures.md: message by message",
    ],
    tools: [
      "Attach, registration, Milenage authentication, reject causes: srsRAN, srsEPC and Open5GS",
      "Wireshark / tshark decode S1AP, NGAP, NAS and HTTP/2",
    ],
    run: "./scripts/failure_lab.sh 5g k",
  },
  bandwidth: {
    kicker: "Setup · bandwidth",
    title: "How it is set up: changing the cell size",
    config: [
      "4G: **--enb.n_prb** 25 / 50 / 100 for 5 / 10 / 20 MHz (enb.conf has 50)",
      "5G 20 MHz: **gnb.yaml** channel_bandwidth_MHz 20, srate 23.04, coreset0_index 12; **ue.conf** nof_prb 106",
      "5G 10 MHz: 10, srate 11.52, coreset0_index 6 on the gNB; nof_prb 52, srate 11.52e6 on the UE",
      "Both ends must match, or the UE does not find the cell",
    ],
    built: [
      "t15_experiments.sh: one run per setting, passed on the command line (no file edits)",
      "Each run: start, ping and TCP both ways, radio metrics saved, stop",
      "results/t15/<time>/summary.csv: one row per run",
    ],
    tools: [
      "Cell options and command-line overrides: srsRAN",
      "Scheduler and link adaptation in the eNB and gNB",
      "iperf3, ping",
    ],
    run: "./scripts/t15_experiments.sh 4g_bw10 4g_bw20 5g_bw10 5g_bw20",
  },
  potential: {
    kicker: "Setup · 5G potential",
    title: "How it is set up: one measured block, calculated peaks",
    config: [
      "**gnb.yaml**: ss2_type common, dci_format_0_1_and_1_1 false (srsUE decodes only DCI 1_0)",
      "mcs_table qam64; 106 PRB at 20 MHz",
      "No run of its own: the measured point is T15's 5g_bw20 run",
    ],
    built: [
      "analysis/tbs.py: the TS 38.214 TBS calculation (resource elements, modulation, code rate, layers)",
      "Checked against the gNB log: the 7941-byte block",
      "make_charts.py: the chart, hatched bars = calculated",
    ],
    tools: [
      "The formula: 3GPP TS 38.214",
      "The DCI 1_0 limit: srsUE",
      "Python, matplotlib",
    ],
    run: "python3 analysis/tbs.py",
  },
  latency: {
    kicker: "Setup · latency",
    title: "How it is set up: the scheduling-request period",
    config: [
      "4G: **rr.conf** period = 20; for 5 ms, a copy with period = 5 via --enb_files.rr_config",
      "5G: **sr_period_ms** is 20 by default; for 5 ms, cell_cfg pucch --sr_period_ms 5",
      "100 pings at 0.2 s to the core-side server",
    ],
    built: [
      "capture_layer_logs.sh: PHY, MAC, RLC, PDCP and RRC logs turned up for one short run",
      "One ping followed through every layer: docs/radio_layers.md",
      "measure.sh's ping test",
    ],
    tools: [
      "The scheduling request on the PUCCH: 3GPP",
      "Per-layer logs and the SR period option: srsRAN",
    ],
    run: "GNB_ARGS=\"cell_cfg pucch --sr_period_ms 5\" ./scripts/start_5g.sh && ./scripts/measure.sh 5g_sr5",
  },
  noise: {
    kicker: "Setup · channel noise",
    title: "How it is set up: GNU Radio between the gNB and the UE",
    config: [
      "**gnuradio/noise_channel.grc**: ZMQ in, + Gaussian noise, ZMQ out, for each direction",
      "Ports: gNB 2000 / 2001, the channel in the middle, UE 2100 / 2101",
      "**gnb_multi_ue.yaml**: 10 MHz (11.52 Msps), so GNU Radio keeps up",
      "Downlink sweep: **--olla_max_cqi_offset 15** (srsUE always reports CQI 15)",
    ],
    built: [
      "The flowgraph: noise source, adder, power meter, XML-RPC on port 8098",
      "start_5g_noise.sh: compiles it with grcc, starts the gNB, the UE, then the channel",
      "noise.sh dl|ul <dB>: changes the noise while it runs",
      "noise_sweep_5g.sh: steps the noise, records the MCS and the rate",
    ],
    tools: [
      "GNU Radio blocks: fast noise source, add, ZMQ REQ/REP, XML-RPC server",
      "Link adaptation and OLLA in the gNB",
    ],
    run: "./scripts/start_5g_noise.sh && ./scripts/noise.sh ul -20",
  },
  web: {
    kicker: "Setup · web and video",
    title: "How it is set up: a web server on the core side",
    config: [
      "Server on **10.45.0.1:8080** (5G), or 172.16.0.1:8080 (4G on srsEPC): behind the UPF",
      "Content in /tmp/cm-web, made on the first start",
    ],
    built: [
      "web_service.sh: a 2.1 MB page (HTML, CSS, JS, 12 images) and a 30 s 720p HLS video, made with ffmpeg",
      "measure_web.sh: page load over 6 parallel connections; video start = playlist + first 2 s segment",
      "Run from inside the UE's namespace, with new connections each time",
    ],
    tools: [
      "ffmpeg, curl, Python's http.server",
      "The HLS format",
    ],
    run: "./scripts/web_service.sh start && ./scripts/measure_web.sh 5g",
  },
  voice: {
    kicker: "Setup · voice QoS",
    title: "How it is set up: a 5QI 1 flow for voice",
    config: [
      "Voice: iperf3 UDP at 64 kbit/s, 160-byte packets (like G.711), port 5203",
      "**voice_qos.sh** adds a PCC rule in Open5GS: 5QI 1, GBR 128 / MBR 256 kbit/s, ARP 2",
      "Filter: permit out udp from any 5203 to assigned (downlink)",
      "srsUE built with **srsran4g_nr_extra_drb.patch**",
    ],
    built: [
      "measure.sh's mix test: voice next to a TCP download",
      "voice_qos.sh on | off | show",
      "The srsUE patch: stock srsUE refused the second radio bearer",
    ],
    tools: [
      "PCC rules, the SMF's QoS flow, the UPF's classifier: Open5GS",
      "A second DRB, 5QI 1 scheduled first: the srsRAN gNB",
      "Jitter measured by iperf3",
    ],
    run: "./scripts/voice_qos.sh on && ./scripts/start_5g.sh && TESTS=mix ./scripts/measure.sh 5g_voice",
  },
  rlc: {
    kicker: "Setup · RLC queue",
    title: "How it is set up: the size of the gNB's queue",
    config: [
      "srsRAN's default for 5QI 9 (RLC AM): 16384 SDUs / **6172672 bytes**",
      "**config/5g/qos_rlc256k.yaml**: the same entry with a 256 KB queue, as a second -c file",
      "**RLC_QUEUE=256k** on start_5g.sh or start_5g_noise.sh",
    ],
    built: [
      "rlc_queue.sh: 6.2 MB, 1 MB, 256 KB and 64 KB, about 7 min each",
      "Reads dl_bs (bytes queued) from the gNB console every second during a download",
      "Then measure.sh: ping, TCP, voice next to TCP",
    ],
    tools: [
      "Per-5QI RLC settings and the dl_bs metric: srsRAN Project",
    ],
    run: "./scripts/rlc_queue.sh 6172672 262144",
  },
  cores: {
    kicker: "Setup · 5G cores",
    title: "How it is set up: free5GC in place of Open5GS",
    config: [
      "**config/free5gc/**: one YAML per function (AMF, SMF, UPF, NRF, AUSF, UDM, ...)",
      "Same PLMN 001/01, TAC 7, SST 1, so config/5g stays as it is",
      "AMF at 127.0.0.18:38412, UEs in 10.60.0.0/16",
      "**config/patches/**: gtp5g on kernel 6.19, go-upf with gtp5g 0.10.3",
    ],
    built: [
      "install_free5gc.sh: Go, the gtp5g kernel module and free5GC from source",
      "start_free5gc.sh, stop_free5gc.sh; CORE=free5gc in start_5g.sh",
      "analysis/t29_signalling.py: time in the core, from the captures",
    ],
    tools: [
      "free5GC 4.3.0 (NRF discovery, OAuth2 tokens) and Open5GS (SCP) as they ship",
      "The gtp5g kernel module",
    ],
    run: "./scripts/start_free5gc.sh && CORE=free5gc ./scripts/start_5g.sh",
  },
  ues: {
    kicker: "Setup · many UEs",
    title: "How it is set up: a broker for up to six UEs",
    config: [
      "**gnb_multi_ue.yaml**: a 10 MHz cell",
      "UE i: ports 2i00 / 2i01, namespace ue<i>, its own IMSI (EXTRA_IMSIS in subscriber.env)",
      "**qos_priority.sh**: a subscriber's ARP priority in Open5GS (1 = highest)",
      "srsUE built with **srsran4g_nr_multi_ue.patch**",
    ],
    built: [
      "gnuradio/multi_ue_broker.py: copies the downlink to every UE, adds the uplinks (×0.1)",
      "start_5g_multi_ue.sh (NUM_UES = 1 to 6)",
      "saturation_sweep_5g.sh: k of the N UEs loaded at once",
      "The patch: the 2nd UE was a copy of the 1st",
    ],
    tools: [
      "The broker idea: srsRAN's multi-UE tutorial",
      "The gNB's QoS-aware scheduler, using the ARP",
      "The ARP sent over NGAP: Open5GS",
    ],
    run: "NUM_UES=5 ./scripts/start_5g_multi_ue.sh && ./scripts/saturation_sweep_5g.sh",
  },
  features: {
    kicker: "Setup · slices and CU/DU",
    title: "How it is set up: two slices, a split base station",
    config: [
      "Slice 2 = SST 3, SD 1 in **gnb.yaml**, **amf.yaml**, **nssf.yaml**, **smf.yaml**",
      "DNN iot: 10.46.0.0/16 on **ogstun2**; the slice-2 SIM and its AMBR in subscriber.env",
      "**cu.yaml** (RRC, PDCP, NGAP) + **du.yaml** (RLC, MAC, PHY, ZMQ), F1 on the loopback",
    ],
    built: [
      "configure_open5gs.sh creates ogstun2",
      "slices.sh: UE2 on slice 2, tc cap on ogstun2, both UEs measured, NGAP capture",
      "cu_du_split.sh: gnb vs srscu + srsdu, same measurement, F1AP capture",
    ],
    tools: [
      "Slice selection (NSSF, AMF, SMF): Open5GS",
      "srscu, srsdu and F1: srsRAN Project",
      "tc: Linux",
    ],
    run: "./scripts/slices.sh;  ./scripts/cu_du_split.sh",
  },
  edge: {
    kicker: "Setup · edge vs cloud",
    title: "How it is set up: moving the server away with tc netem",
    config: [
      "**DELAYS** = 0 10 25 50 100 ms, added to the round trip",
      "The same server (web_service.sh) for every delay",
    ],
    built: [
      "edge_cloud.sh: tc netem on the core's interface towards the UE, then measure_web.sh at each delay",
      "results/edge_cloud/<label>/<time>/summary.csv",
    ],
    tools: [
      "tc netem: Linux",
      "curl, HLS",
    ],
    run: "./scripts/start_5g.sh && ./scripts/edge_cloud.sh 5g",
  },
  fixes: {
    kicker: "Setup · fixes",
    title: "How it is set up: where each fix lives",
    config: [
      "**config/5g/ue.conf**: tx_gain 1 (was 50)",
      "**start_5g.sh**: ogstun txqueuelen 5000",
      "**config/patches/**: the two srsUE patches, applied by build_srsran4g.sh",
      "**qos_rlc256k.yaml**, **voice_qos.sh**: the 256 KB queue and the 5QI 1 flow",
    ],
    built: [
      "A warm-up before measuring (saturation_sweep_5g.sh) and a grace period in the watchdog: the ZMQ backlog",
      "tc caps in qos_cap.sh and slices.sh (the AMBR is not enforced)",
      "--olla_max_cqi_offset in noise_sweep_5g.sh",
      "One document per problem in docs/",
    ],
    tools: [
      "The causes: srsUE (gain, CQI 15, multi-UE, DRB), srsRAN (queue size), Open5GS (AMBR)",
    ],
    run: "./scripts/test.sh 4g 5g multi",
  },
  alwaysOn: {
    kicker: "Setup · always on",
    title: "How it is set up: a supervisor and a soak test",
    config: [
      "**config/systemd/srsran-network.service**: network.sh run at boot, restarted on failure",
      "Checks every 10 s; 3 failures → RAN restart; 180 s grace after each start",
      "Logs in /var/log/srsran-network (events.log, run.log)",
    ],
    built: [
      "network.sh up | down | status | install: core, 2 UEs on 2 slices, Internet, voice QoS, watchdog",
      "soak.sh: pings and iperf3 every minute, into a CSV",
      "scripts/lib/soak_summary.py (with tests): the summary",
    ],
    tools: [
      "systemd, iptables NAT, tc",
      "Everything in the main slides",
    ],
    run: "./scripts/network.sh up && ./scripts/soak.sh 1",
  },
  mcs: {
    kicker: "Setup · MCS cap",
    title: "How it is set up: the highest MCS allowed",
    config: [
      "4G: **--scheduler.pdsch_max_mcs / pusch_max_mcs** = 28, 20, 10, 5",
      "5G: **pdsch / pusch --max_ue_mcs** on the gNB command line",
      "4G 64-QAM uplink: a sib.conf copy and --rrc.ue_category=5",
    ],
    built: [
      "The 4g_mcs* and 5g_mcs* runs in t15_experiments.sh",
      "Radio metrics saved per run (MCS, CQI, SNR)",
    ],
    tools: [
      "MCS limits in the srsRAN schedulers",
      "MCS tables: 3GPP",
    ],
    run: "./scripts/t15_experiments.sh 4g_mcs10 5g_mcs10",
  },
  cpu: {
    kicker: "Setup · CPU",
    title: "How it is set up: CPU time per program",
    config: [
      "**CPU_PROCS** in measure.sh: srsenb, srsue, gnb, srscu, srsdu, srsepc, the core functions, iperf3",
      "Default cells: 4G 10 MHz, 5G 20 MHz",
    ],
    built: [
      "measure.sh: CPU counters before and after every iperf3 run, summed per program",
      "Cores used = CPU time / wall time; machine totals from /proc/stat",
    ],
    tools: [
      "Linux process accounting (/proc)",
    ],
    run: "./scripts/start_5g.sh && ./scripts/measure.sh 5g",
  },
  uplinkGain: {
    kicker: "Setup · 5G uplink gain",
    title: "How it is set up: the UE's tx_gain",
    config: [
      "**config/5g/ue.conf**: tx_gain = 1 (was 50)",
      "gnb.yaml tx_gain / rx_gain 75: ignored by the gNB's ZMQ radio",
      "srsUE ignores tx_gain ≤ 0, so 1 is the lowest setting",
    ],
    built: [
      "The diagnosis, from the source: rf_zmq_imp.c (srsUE), radio_session_zmq_impl.cpp (gNB)",
      "Runs at several gains, SINR and MCS from the gNB console: docs/5g_uplink_gain.md",
    ],
    tools: [
      "srsUE scales its samples by 10^(gain/20)",
      "The gNB's ZMQ radio has no gain",
    ],
    run: "UE_ARGS=\"--rf.tx_gain=50\" ./scripts/start_5g.sh",
  },
  ambr: {
    kicker: "Setup · rate caps",
    title: "How it is set up: AMBR in the core, tc on the host",
    config: [
      "**qos_cap.sh <Mbps>**: the UE-AMBR and session AMBR in Open5GS (default 1 Gbit/s)",
      "**qos_cap.sh tc <Mbps>**: tc on the core's interface, for the UE's address",
      "The AMBR applies from the UE's next registration",
    ],
    built: [
      "qos_cap.sh (set, show, off)",
      "The finding: signalled over NGAP, enforced by neither the UPF nor the gNB (docs/5g_qos_cap.md)",
    ],
    tools: [
      "The AMBR in the subscriber data and NGAP: Open5GS",
      "tc: Linux",
    ],
    run: "./scripts/qos_cap.sh tc 10",
  },
  core4g: {
    kicker: "Setup · 4G cores",
    title: "How it is set up: CORE=open5gs for 4G",
    config: [
      "**config/4g/epc.conf**: srsEPC, the default",
      "**config/4g/mme.yaml**: Open5GS's MME, with its SGW, HSS and PCRF (configure_open5gs.sh)",
      "The same eNB and UE configuration for both",
    ],
    built: [
      "start_4g.sh with CORE=open5gs: the eNB talks to Open5GS's MME",
      "The same measure.sh runs on both: docs/4g_open5gs.md",
    ],
    tools: [
      "srsEPC (srsRAN 4G); Open5GS's 4G core (MME, SGW, HSS over Diameter)",
    ],
    run: "CORE=open5gs ./scripts/start_4g.sh && ./scripts/measure.sh 4g_open5gs",
  },
  gain4g: {
    kicker: "Setup · 4G gain sweep",
    title: "How it is set up: eNB and UE tx_gain together",
    config: [
      "**config/4g/enb.conf**, **ue.conf**: tx_gain 80 (rx_gain 40 on the eNB)",
      "Sweep: 80, 50, 30, 10, 1 on both, via ENB_ARGS / UE_ARGS",
    ],
    built: [
      "gain_sweep_4g.sh: start, measure, read the eNB's JSON report (UL SNR and MCS, DL CQI)",
      "docs/4g_gain_sweep.md",
    ],
    tools: [
      "The eNB's JSON metrics report: srsENB",
      "Gain scaling in the ZMQ driver: srsRAN 4G",
    ],
    run: "./scripts/gain_sweep_4g.sh",
  },
};
