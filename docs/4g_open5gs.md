# 4G on the Open5GS core (T19)

4G normally runs on srsEPC and 5G on Open5GS, so part of any 4G vs. 5G difference could come from the core. Open5GS also has a full 4G core (EPC), so the same eNB and UE can attach through it instead. srsEPC stays the default; Open5GS is an option.

## Running it

The 4G functions run all the time next to the 5G ones; only the eNB decides which core it uses.

```bash
./scripts/configure_open5gs.sh             # native: once after pulling (it used to disable the 4G functions)
./scripts/install_open5gs_docker.sh && ./scripts/configure_open5gs_docker.sh   # Docker: rebuilds the image with them

CORE=open5gs ./scripts/start_4g.sh         # prints "Network attach successful. IP: 10.45.0.x"
sudo ip netns exec ue1 ping 10.45.0.1      # UE -> core side, through the radio link
SERVER_IP=10.45.0.1 ./scripts/measure.sh 4g_open5gs
./scripts/stop_4g.sh
```

`start_4g.sh` checks that the Open5GS 4G functions are running, does not start srsEPC, points the eNB's S1 at the Open5GS MME (`--enb.mme_addr=127.0.0.2`), and sets the `ogstun` queue to 5000 packets as `start_5g.sh` does (`OGSTUN_QLEN`). Everything else (cell, radio, UE, SIM) is `config/4g` unchanged. With `CORE=open5gs` set for `measure.sh` too (e.g. `export CORE=open5gs`), it uses `10.45.0.1` without `SERVER_IP`. `t15_experiments.sh` and `gain_sweep_4g.sh` always use srsEPC, since they compare against the srsEPC baselines. The eNB captures (`/tmp/enb_s1ap.pcap`, `/tmp/enb_mac.pcap`) work the same way; the S1AP messages now go to `127.0.0.2`.

There is no new subscriber: Open5GS's HSS reads the same MongoDB `subscribers` collection as the 5G UDR, and the UE's IMSI `001010123456780` is already there with APN `internet` (the 4G UE asks for no APN, so it gets the default).

## What changes in the core

| Role | srsEPC (default) | Open5GS (`CORE=open5gs`) |
|---|---|---|
| MME (S1AP, NAS) | `srsepc`, `127.0.1.100` | `open5gs-mmed`, `127.0.0.2` ([`config/4g/mme.yaml`](../config/4g/mme.yaml): PLMN 001/01, TAC 7) |
| HSS (keys, authentication vectors) | built into srsEPC, `config/4g/user_db.csv` | `open5gs-hssd`, `127.0.0.8`, MongoDB; the MME asks it over Diameter (S6a) |
| Serving gateway | srsEPC's SPGW (one process) | SGW-C `127.0.0.3` (GTP-C from the MME) and SGW-U `127.0.0.6` (GTP-U from the eNB) |
| PDN gateway | srsEPC's SPGW, `srs_spgw_sgi` `172.16.0.1` | SMF as PGW-C `127.0.0.4`, UPF as PGW-U `127.0.0.7`, `ogstun` `10.45.0.1`: the same SMF and UPF as 5G |
| PCRF (policy) | none | `open5gs-pcrfd`, `127.0.0.9`, Diameter Gx from the SMF |
| UE address | `172.16.0.0/24` | `10.45.0.0/16`, the same pool as 5G |

The attach messages between UE, eNB, and MME are the same 4G NAS and S1AP procedures as in [4g_attach.md](4g_attach.md). Inside the core there are more hops: the MME gets the authentication vectors from the HSS over Diameter instead of a local file, and user data goes eNB → SGW-U → UPF (two GTP-U tunnels) instead of eNB → SPGW. The MME log (`/var/log/open5gs/mme.log`) shows the attach (`Attach complete`, IMSI, APN `internet`) and the detach on stop.

## Baseline

`CORE=open5gs ./scripts/start_4g.sh && SERVER_IP=10.45.0.1 ./scripts/measure.sh 4g_open5gs`: 100 pings, 3 × 20 s TCP each way. Run [`results/4g_open5gs/20261210-111419`](../results/4g_open5gs/20261210-111419/summary.csv), against the srsEPC run on the same laptop ([`results/4g/20261207-183021`](../results/4g/20261207-183021/summary.csv)). Core Ultra 7 255H, Ubuntu 26.04, no VM, Open5GS 2.8.0 in Docker (host network); 10 MHz cell, `config/4g` unchanged.

| | srsEPC | Open5GS | Difference |
|---|---|---|---|
| Ping avg (min–max) | 28.0 ms (19.5–43.5) | 30.4 ms (19.7–42.6) | +2.5 ms |
| Ping loss | 0% | 0% | |
| TCP downlink, mean (range) | 32.02 Mbps (31.93–32.09) | 31.72 Mbps (31.67–31.82) | −0.9% |
| TCP uplink, mean (range) | 19.83 Mbps (19.81–19.87) | 19.21 Mbps (19.19–19.24) | −3.1% |
| TCP retransmits per run, DL / UL | 23.7 / 21.3 | 25.0 / 23.7 | |

## What it means

The core makes almost no difference to 4G in this setup. The radio link sets the throughput (DL at MCS 28, UL at the 16-QAM limit, `docs/t15_radio_experiments.md`), and ZMQ and srsUE set the latency.

- **Ping:** +2.5 ms, which is less than the spread within one run (mdev ~6.5 ms on both). Not a real difference on this evidence.
- **Downlink:** −0.9%, within what separate runs differ by.
- **Uplink:** −3.1%. The three runs on each core are very close together (±0.03 Mbps), so this gap is consistent within a run, but the two runs were taken three days apart. The extra GTP-U hop on the Open5GS path (SGW-U → UPF) could cost a little; this was not checked further.

So results taken on srsEPC (T7, T15, T24) stay valid for 4G, and T31 can compare 4G and 5G on the same core (Open5GS) to remove the core from the comparison. As with all results here, these are numbers for this setup, not for 4G cores in general.

Only the Docker core was tested (on the laptop above). The native path (`configure_open5gs.sh`) has the same changes, but has to be run once on a PC with the PPA packages (Ubuntu 24.04) to confirm it.
