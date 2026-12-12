# free5GC as a second 5G core (T29): plan

Status: **in progress.** This file becomes the T29 write-up when the work is done.

## Progress (12/12)

- **Step 0, gtp5g:** v0.10.3 does not build on kernel 6.19 as released. Kernel 6.19 changed `proto_ops->connect()` to take `struct sockaddr_unsized *`, but gtp5g only switches to it from 7.0. `config/patches/gtp5g_kernel_6_19.patch` moves the version check to 6.19, after which the module builds and is signed. The kernel refuses it (`Key was rejected by service`) until the MOK key is enrolled, and enrolment needs a reboot at the console. **Next: reboot, enrol the key, then `./scripts/install_free5gc.sh gtp5g`.**
- **Step 1:** done. free5GC v4.3.0, Go 1.26.12 in `/usr/local/go`, all NFs and the webconsole backend in `~/free5gc/bin`.
- **Steps 2–3:** done. `config/free5gc/`, `start_free5gc.sh` / `stop_free5gc.sh` (they stop and restart the Open5GS containers but keep its MongoDB), `configure_free5gc.sh` (6 SIMs through the webconsole API).
- **Step 4, control plane only (no UPF yet):** checkpoints 1 and 2 pass. NG Setup with the AMF at 127.0.0.18 succeeds through a gNB command-line override (`cu_cp amf --addr`), so `gnb.yaml` is unchanged. Registration of IMSI 001010123456780 completes (5G-AKA, Security Mode, Registration Accept/Complete) with slice SST 1 and no SD. The PDU session fails in the SMF (`UE IP pool exhausted`) because no UPF is associated, as expected before gtp5g loads.

Goal: run the same gNB, srsUE and SIM against free5GC instead of Open5GS, and compare the two cores. Deliverables: a registration capture and a `measure.sh` run on each core, and the comparison notes in this file.

## Timing and blockers

- **Timing.** The pitch is on 16/17 Dec and the critical path (T30 → T31 → T32) has not started. T29 is a stretch task: give it one person for about one day, with two go/no-go checks (steps 0 and 4). If a check fails, stop and write up why. That still counts as comparison notes.
- **Blocker 1: free5GC's UPF needs the `gtp5g` kernel module**, also in Docker (free5gc-compose). On the reference PC (Fedora 42, kernel 6.19.14):
  - Secure Boot is on, so the module must be signed with a MOK key (`mokutil --import`, then a reboot to enrol the key).
  - `kernel-devel` for the running kernel is not installed.
  - gtp5g must build on kernel 6.19: check the newest release.
- **Blocker 2: Go is not installed.** free5GC is built from source with Go.

## Choice: native build, not Docker

free5gc-compose still needs gtp5g on the host. It also puts the core on a bridge network, which complicates routing to the UE and to the iperf3 server. A native build needs only a Go tarball and `make`, and works the same way on Fedora and Ubuntu. This fits the "bare metal first" rule in [PROJECT_PLAN.md](../PROJECT_PLAN.md).

## Steps

### 0. Go/no-go check (about 30 min)

- Install `kernel-devel` and `gcc`.
- Build gtp5g at the version that free5GC's release notes require.
- Sign the module, enrol the MOK key, reboot, and run `modprobe gtp5g`.
- **If the module does not load, stop T29** and record the reason here.

### 1. `scripts/install_free5gc.sh` (about 2 h)

- Pin `FREE5GC_TAG`, `GTP5G_TAG` and `GO_VERSION` in `config/versions.env`.
- Install Go from the official tarball into `/usr/local/go`.
- Clone free5GC with its submodules at the tag and run `make` (all NFs and the webconsole backend).
- Build and install gtp5g, with a module-signing step for Secure Boot PCs.
- Reuse the MongoDB that already runs on `127.0.0.1:27017`. free5GC uses its own `free5gc` database, so the Open5GS data stays untouched.

### 2. `config/free5gc/` and start/stop scripts (about 2 h)

Change free5GC's config so that `config/5g/gnb.yaml` and `config/5g/ue.conf` stay as they are:

| Setting | free5GC default | Our value |
|---|---|---|
| PLMN | 208/93 | 001/01 (AMF, SMF, AUSF, NSSF, NRF) |
| TAC | 1 | `000007` |
| Slice | SST 1, SD 010203 | SST 1 with no SD, as the gNB sends it |
| DNN | internet | internet |
| AMF NGAP | 127.0.0.18:38412 | unchanged |
| UPF N3 | 127.0.0.8 | unchanged |
| UE pool | 10.60.0.0/16 | 10.60.0.0/16 |

- **Server address on the core side.** free5GC has no `ogstun` with an address. Put the iperf3 server address on a dummy interface (for example `10.60.255.254`), and check that the SMF never gives that address to a UE.
- **`start_free5gc.sh` / `stop_free5gc.sh`:**
  - Start the NFs in order: NRF first, UPF before SMF.
  - Stop Open5GS while free5GC runs (`docker compose stop`, or the systemd units). Most addresses and ports do not clash (free5GC SBI on port 8000, Open5GS on 7777), but GTP-U and PFCP binds overlap, and a second core would skew the CPU numbers.
  - Remove the dummy interface on stop.

### 3. Subscriber (about 1 h)

- `scripts/configure_free5gc.sh` adds the IMSI, K and OPc from `config/5g/subscriber.env` through the webconsole REST API (log in, then `POST /api/subscriber/...`).
- Fallback: write the MongoDB collections directly (authenticationSubscription, amData, smData, smfSelection, policy data).

### 4. Connect the RAN (about 2 h, second go/no-go check)

- Add `CORE=free5gc` to `start_5g.sh`, as `CORE=open5gs` works in `start_4g.sh`:
  - skip the Open5GS check and check free5GC instead;
  - point the AMF at `127.0.0.18`, through a second `-c` override file if the gNB accepts more than one, otherwise through a small `config/5g/gnb_free5gc.yaml`;
  - skip the `ogstun` queue step.
- Checkpoints, in order:
  1. NG Setup succeeds (`Connection to AMF ... completed`);
  2. registration succeeds;
  3. `PDU Session Establishment successful`;
  4. `ping 10.60.255.254` works from the `ue1` netns.
- **Risk:** srsUE (23.11) and free5GC may disagree on NSSAI or security settings. If registration fails, keep the capture of the reject and write it up here, as in T23.

### 5. Measurements (about 1 h)

Run both cores on the reference PC in the same session:

```bash
CORE=free5gc ./scripts/start_5g.sh && SERVER_IP=10.60.255.254 ./scripts/measure.sh 5g_free5gc
./scripts/start_5g.sh && SERVER_IP=10.45.0.1 ./scripts/measure.sh 5g
```

- Add free5GC's process names to `CPU_PROCS` in `measure.sh` (`upf`, `amf`, `smf`).
- Capture `/tmp/gnb_ngap.pcap`, and `lo` on port 8000: free5GC's SBI is plain HTTP/2 by default, so Wireshark shows the calls between NFs.

### 6. Write-up (about 1–2 h)

Replace this plan with the results, in the style of [4g_open5gs.md](4g_open5gs.md), and mark T29 done in PROJECT_PLAN.md.

## What to compare

| Aspect | Open5GS | free5GC | Why it matters |
|---|---|---|---|
| Language and setup | C; PPA or Docker | Go; build from source plus a kernel module | effort, portability |
| UPF data plane | user space, TUN (`ogstun`) | kernel (`gtp5g`) | CPU, latency |
| Registration | NGAP/NAS + SBI | same procedures; compare message count and time to PDU session | standards conformance |
| Ping, TCP DL/UL | existing baseline | new run | does the core matter? (T19: not for 4G) |
| UDP+TCP mix jitter | 28.6 ms voice jitter ([T18](t18_udp_cpu_services.md)) | new run | tests T18's bufferbloat explanation: gtp5g has no 5000-packet `ogstun` queue |
| CPU | UPF 2–6% of a core | UPF work is kernel time: compare totals | where the work happens |

The mix-jitter row is the most interesting result for the pitch. It tests T18's explanation of 5G's high voice jitter, which T18 did not check.

## Deliverables

- `scripts/install_free5gc.sh`, `configure_free5gc.sh`, `start_free5gc.sh`, `stop_free5gc.sh`
- `config/free5gc/` and the new pins in `config/versions.env`
- `CORE=free5gc` in `start_5g.sh`, and the new process names in `measure.sh`
- `results/5g_free5gc/<timestamp>/`
- This file, with the results
