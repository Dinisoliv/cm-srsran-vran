# free5GC as a second 5G core (T29)

The same gNB, srsUE and SIM, with free5GC (Go, kernel UPF) instead of Open5GS (C, user-space UPF). The two cores give the same ping, TCP and UDP results. free5GC needs more signalling and is slower to register a UE. The voice jitter next to a TCP download is the same on both cores, which shows that it does not come from the `ogstun` queue, as [T18](t18_udp_cpu_services.md) had guessed.

## Running it

```bash
./scripts/install_free5gc.sh             # once: gtp5g (kernel module), Go, free5GC v4.3.0; see "Install" below
./scripts/start_free5gc.sh               # stops Open5GS (keeps its MongoDB), starts the free5GC NFs
./scripts/configure_free5gc.sh           # once: the 6 SIMs of config/5g/subscriber.env, via the webconsole API
CORE=free5gc ./scripts/start_5g.sh       # prints "PDU Session Establishment successful. IP: 10.60.0.1"
sudo ip netns exec ue1 ping 10.60.255.254
CORE=free5gc ./scripts/measure.sh 5g_free5gc
./scripts/stop_5g.sh && ./scripts/stop_free5gc.sh   # starts Open5GS again
```

`config/5g/` stays the same. `start_5g.sh` with `CORE=free5gc` points the gNB at free5GC's AMF (`cu_cp amf --addr 127.0.0.18`) and skips the `ogstun` queue step. [`config/free5gc/README.md`](../config/free5gc/README.md) lists what changed from upstream's config: PLMN 001/01, TAC 7, SST 1 with no SD, one UE pool `10.60.0.0/16`. free5GC has no `ogstun` with an address, so `start_free5gc.sh` puts the iperf3/ping server `10.60.255.254` on a dummy interface (`f5gc-srv`) inside the UE pool. Logs: `/tmp/free5gc/<nf>.log`.

## Install: two version problems on kernel 6.19

The UPF forwards packets in the kernel, through the out-of-tree `gtp5g` module. On the reference PC (Fedora 42, kernel 6.19.14, Secure Boot on) this took three fixes:

1. **gtp5g v0.10.3 does not build on 6.19.** Kernel 6.19 changed `proto_ops->connect()` to take `struct sockaddr_unsized *`, but gtp5g only switches to it from 7.0. [`config/patches/gtp5g_kernel_6_19.patch`](../config/patches/gtp5g_kernel_6_19.patch) moves the check to 6.19.
2. **Secure Boot rejects unsigned modules** (`Key was rejected by service`). `install_free5gc.sh gtp5g` signs the module with its own key (`/var/lib/gtp5g-mok/`) and queues the key with `mokutil --import`. It then asks for a one-time password and a reboot, and the key is enrolled at the blue MOK Manager screen. This is needed once per PC.
3. **free5GC v4.3.0's UPF refuses gtp5g 0.10.3:** `version mismatch: gtp5g version(0.10.3) should be 0.9.3 <= version < 0.10.3`. 0.10.2 is no way out, because it lacks the kernel 6.18+ fixes that 0.10.3 adds (`inet_dscp.h`, `dev->lltx`). 0.10.3 talks to the UPF over the same netlink interface as 0.10.2 (its changes are bug fixes and kernel support). So [`config/patches/free5gc_upf_gtp5g_0_10_3.patch`](../config/patches/free5gc_upf_gtp5g_0_10_3.patch) raises the UPF's limit to `< 0.10.4`, and `install_free5gc.sh core` applies it.

On an Ubuntu 24.04 PC (kernel 6.8, no Secure Boot) none of this should be needed, but that was not tested.

**Native, not Docker:** free5gc-compose still needs gtp5g on the host, and it puts the core on a bridge network. The native build needs only Go and `make`.

## Registration

Capture: [`captures/5g/registration_free5gc_ngap_sbi_pfcp.pcap`](../captures/5g/registration_free5gc_ngap_sbi_pfcp.pcap) (`tcpdump -i lo 'sctp or tcp port 8000 or udp port 8805'`). free5GC's SBI is plain HTTP/2 on port 8000, so open it with *Decode As → TCP port 8000 → HTTP2*. The Open5GS capture is from T12 ([5g_registration.md](5g_registration.md)).

The NAS and NGAP procedures are the same: 5G-AKA, Security Mode, Initial Context Setup, then the PDU session. srsUE and free5GC agreed on everything (NSSAI, security algorithms) on the first try, once the slice had no SD. The difference is inside the core:

| From InitialUEMessage to PDUSessionResourceSetupResponse | Open5GS 2.8.0 | free5GC v4.3.0 |
|---|---|---|
| Time | 323 ms | 465 ms |
| NGAP messages | 13 | 15 |
| SBI requests | 46 | 71 |
| … service operations (UDM, UDR, AUSF, PCF, SMF, …) | 25 | 34 |
| … relayed through the SCP (indirect communication) | 21 | 0 |
| … NRF discovery | 0 (done by the SCP) | 17 |
| … OAuth2 token requests to the NRF | 0 | 20 |
| PFCP messages | 2 | 2 |

Time the core takes to answer the UE, between NAS messages:

| Step | Open5GS | free5GC |
|---|---|---|
| Registration request → Authentication request | 5.8 ms | 32.0 ms |
| Authentication response → Security mode command | 9.1 ms | 6.2 ms |
| Security mode complete → InitialContextSetupRequest | 12.8 ms | 48.7 ms |
| PDU session request → PDUSessionResourceSetupRequest | 10.9 ms | 74.8 ms |
| **Total in the core** | **38.6 ms** | **161.7 ms** |

The ~140 ms difference is almost all inside the core. The radio steps (UE answers, RRC) take the same time with both cores. free5GC's NFs talk to each other directly, and each one first asks the NRF where the next NF is and then fetches an OAuth2 token for it. Each of the 20 token requests takes 2–4 ms. Open5GS sends every request to its SCP, which does the discovery itself and uses no OAuth2. free5GC also calls services that Open5GS skips in this setup: NSSF for slice selection, CHF for charging, and the PCF's `influenceData` subscription.

Caveats: the free5GC capture is of the first UE after the core started, so the NFs had nothing cached yet. A second registration was not captured. The two captures were taken on different days (9 and 12 Dec) on the same PC.

### Cold and warm registrations (13 Dec, second PC)

To check that caveat, both cores were captured again on another PC (Ubuntu 24.04, kernel 6.8, i7-1355U, no Secure Boot; `install_free5gc.sh` worked there unchanged), in one session: for each core, the first registration after the core started (cold), then four more with the core still running (warm; the UE and gNB restarted each time). [`analysis/t29_signalling.py`](../analysis/t29_signalling.py) splits a capture into registrations and measures the same four waits as the table above; run on the two captures above, it gives exactly 38.6 and 161.7 ms. Captures and per-registration results: [`results/t29_signalling/ubuntu/`](../results/t29_signalling/ubuntu/summary.csv).

| Time in the core | Open5GS | free5GC | SBI requests (Open5GS / free5GC) | free5GC: NRF discovery, OAuth2 tokens |
|---|---|---|---|---|
| Cold (1st registration) | 28.3 ms | 262.2 ms | 44 / 71 | 16, 20 |
| Warm (2nd to 5th), mean (range) | 34.3 ms (28.2–38.6) | 78.6 ms (70.4–98.2) | 54–58 / 38–39 | 10, 0 |

- **The cold start is most of free5GC's cost.** After the first registration, free5GC needs no more OAuth2 tokens (0 instead of 20): it caches them. Its time in the core falls from 262 to ~79 ms.
- **free5GC is still ~2.3× slower when warm.** It does not cache NRF discovery: every registration repeats the same 10 lookups, most of them in the PDU session step (45–70 ms, against ~9 ms on Open5GS).
- **Open5GS costs the same cold or warm** (28–39 ms). Its SCP does the discovery, and this setup uses no OAuth2. Its warm registrations carry a few more SBI requests than the first (54–58 against 44).
- On this slower PC free5GC's cold start took 262 ms against 162 ms on the Fedora PC; Open5GS took about the same on both (28 against 39 ms).

The data plane was also checked on this PC (`TESTS="ping tcp"`, [`results/5g_free5gc/20261213-164311`](../results/5g_free5gc/20261213-164311/summary.csv)): 51.1 / 47.3 Mbit/s TCP and 28.9 ms ping on free5GC, against 50.7 / 47.8 Mbit/s and 29.7 ms on Open5GS on the same PC (4 Dec, [`results/5g/20261204-154132`](../results/5g/20261204-154132/summary.csv)).

## Measurements

`measure.sh` (ping, TCP, fixed-rate UDP, the UDP+TCP mix, CPU), both cores on 12 Dec, one after the other, on the reference PC (i7-12700H, Fedora 42, kernel 6.19, no VM, power profile `throughput-performance`). 20 MHz cell, `config/5g` unchanged. Runs: Open5GS [`results/5g/20261212-172429`](../results/5g/20261212-172429/summary.csv), free5GC [`results/5g_free5gc/20261212-173522`](../results/5g_free5gc/20261212-173522/summary.csv).

| | Open5GS | free5GC |
|---|---|---|
| Ping avg (min–max), loss | 29.4 ms (18.3–39.8), 0% | 28.2 ms (17.9–38.5), 0% |
| TCP downlink, mean (runs) | 53.37 Mbps (52.79, 53.68, 53.63) | 53.60 Mbps (53.90, 53.63, 53.27) |
| TCP uplink, mean (runs) | 66.95 Mbps (67.35, 67.01, 66.48) | 66.98 Mbps (67.17, 66.82, 66.96) |
| TCP retransmits per run, DL / UL | 46 / 17 | 114 / 18 |
| UDP DL 5/15/30M: jitter, loss | 0.46 / 0.52 / 0.54 ms, 0% | 0.45 / 0.50 / 0.53 ms, 0% |
| UDP UL 5/15/30M: jitter, loss | 3.35 / 1.21 / 0.60 ms, 0% | 3.22 / 1.36 / 0.60 ms, 0% |
| Voice alone → next to TCP: jitter (runs) | 0.38 → **27.8 ms** (28.2, 27.9, 27.4) | 0.31 → **33.8 ms** (27.3, 46.2, 28.0) |
| Video 5M alone → next to TCP: jitter (runs) | 0.54 → 4.5 ms (2.1, 9.4, 2.1) | 0.54 → 15.3 ms (27.1, 7.1, 11.8) |
| UPF CPU, TCP tests (% of one core) | `open5gs-upfd` 5.4% | `upf` 0.5% (control only) |
| Whole machine CPU, TCP / UDP / mix | 19.9 / 13.2 / 16.9% | 18.1 / 14.3 / 15.3% |

### What it means

- **The user plane is the same.** Ping, TCP and UDP agree within the spread of the runs. As with 4G in [T19](4g_open5gs.md), the radio link (ZMQ, srsUE, gNB) sets the numbers, not the core. 5G results taken on Open5GS stay valid.
- **TCP retransmits** differ from run to run on both cores (0 to 181 per run) and do not change the throughput. They are not a core difference on this evidence.
- **The jitter next to TCP does not come from `ogstun`.** T18 found 28.6 ms voice jitter next to a TCP download on 5G and guessed that the 5000-packet `ogstun` queue was the reason (bufferbloat). free5GC has no such queue: its `upfgtp` device is `qdisc noqueue`, and gtp5g sends packets straight into the GTP tunnel. Yet the voice jitter is the same: 27.3 and 28.0 ms in two of three runs, against 27.4–28.2 ms on Open5GS. The third run was even higher, at 46.2 ms. So the TCP download builds its queue past the core. [rlc_queue.md](rlc_queue.md) confirms that it is the gNB's RLC queue: during a download it holds 3–5 MB (461 ms of ping delay), and limiting it to 256 KB cuts the voice jitter from 27.7 to 3.8 ms with no loss of TCP throughput. Video jitter next to TCP varies a lot from run to run on both cores (2–27 ms), so the higher free5GC mean is not a clear difference. This finding matters for the pitch, because it changes T18's explanation.
- **CPU:** free5GC's `upf` process uses almost no CPU, because the forwarding happens in the kernel, in softirq time that no process is charged for. The machine total therefore compares fairly: it is 1–2 points lower with free5GC in TCP and mix and about 1 point higher in UDP. That is within run-to-run spread, and small next to the gNB and srsUE (150–180% of a core each). The core's share of the CPU does not matter in this setup.
- **Control plane:** free5GC is a closer reading of the 3GPP service-based architecture (direct NF-to-NF calls, NRF discovery, OAuth2), and pays for it with about 4× the time in the core per registration (160 vs 40 ms). With one UE that is invisible to a user, but it would add up with many UEs registering at once. That was not tested.

### Power profile

The first free5GC run ([`results/5g_free5gc/20261212-171225`](../results/5g_free5gc/20261212-171225/summary.csv)) ran in `powersave`, because the reboot for the MOK key had reset the profile. Its TCP downlink was 31.6 Mbps (26.7–35.2) and its uplink 46.3 Mbps. It is not used above. This is the effect that `measure.sh` warns about: the ZMQ radio is CPU-bound. After a reboot, check `tuned-adm active` (or `powerprofilesctl get`) before measuring; `meta.txt` records it.

## Comparison

| Aspect | Open5GS | free5GC |
|---|---|---|
| Language, install | C; PPA packages or Docker, minutes | Go; build from source (~5 min) plus an out-of-tree kernel module (signing and a reboot on Secure Boot PCs; two version patches on kernel 6.19) |
| UPF data plane | user space, TUN (`ogstun`, a queue we set to 5000) | kernel (`gtp5g`, `upfgtp`, no queue) |
| SBI | through the SCP, no OAuth2 | direct, NRF discovery and an OAuth2 token per NF pair |
| Registration to PDU session | 323 ms, 38.6 ms of it in the core | 465 ms, 161.7 ms of it in the core |
| Ping, TCP, UDP | baseline | same |
| Voice jitter next to TCP | 27.8 ms | 33.8 ms (27–28 ms in 2 of 3 runs) |
| UPF CPU | 2–6% of a core | ~0.5% (forwarding is kernel time) |

As with all results here, these are numbers for this setup (one UE, ZMQ radio), not for the two cores in general.
