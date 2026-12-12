# 5G with several UEs in one cell (T16)

Up to six srsUEs register to the same gNB at the same time, each with its own SIM, IP and network namespace, and share the 10 MHz cell. With every UE asking for a fixed 6 Mbit/s, the cell keeps up to 4 UEs (24 Mbit/s) and saturates at 5: past that point the throughput stops growing at ~29 Mbit/s and the delay goes from 16 ms to over a second. A UE with a higher priority (ARP) in Open5GS keeps its rate and its 16 ms while the others queue (with 5 UEs; with 6 only if the others have the lowest priority).

## Setup

```bash
./scripts/configure_open5gs.sh          # once: adds the SIMs (IMSI and EXTRA_IMSIS in config/5g/subscriber.env, 6 in all)
./scripts/build_srsran4g.sh             # once: rebuilds srsUE with config/patches/srsran4g_nr_multi_ue.patch
NUM_UES=6 ./scripts/start_5g_multi_ue.sh   # 1-6 UEs, default 2; ~30-80 s: one line per UE (IMSI, IP, C-RNTI)
./scripts/measure_multi_ue.sh           # TCP: each UE alone, then all together, DL and UL (~10 min for 6 UEs)
LABEL=equal ./scripts/saturation_sweep_5g.sh   # UDP: 1, 2, ... N UEs at 6 Mbit/s each (~5 min for 6 UEs)
./scripts/stop_5g.sh
```

```
gNB tx :2000 ──► broker ──► :2100 UE1 rx (netns ue1)     gNB rx :2001 ◄── broker: UE1 + ... + UEN ◄── :2101 UE1 tx
                       ├──► :2200 UE2 rx (netns ue2)                                               ◄── :2201 UE2 tx
                       └──► :2N00 UEN rx (netns ueN)                                               ◄── :2N01 UEN tx
```

- **Cell:** [config/5g/gnb_multi_ue.yaml](../config/5g/gnb_multi_ue.yaml), 10 MHz (52 PRB, 11.52 Msps) as in srsRAN's multi-UE tutorial, instead of 20 MHz, to keep the CPU load of the radios plus the broker down. `coreset0_index: 6` puts the SSB at ARFCN 368410; the automatic choice (367930) was not found by srsUE.
- **Broker:** [gnuradio/multi_ue_broker.py](../gnuradio/multi_ue_broker.py), a GNU Radio flowgraph for 1-6 UEs (`--ues N`). It copies the downlink to every UE and adds the uplinks (each scaled by `ul_gain`, 0.1) into the gNB's receive port. `start_5g_multi_ue.sh` starts it after the gNB and the UEs, as the tutorial does. [gnuradio/multi_ue_broker.grc](../gnuradio/multi_ue_broker.grc) is the same broker for 2 UEs, to open in GNU Radio Companion; GRC cannot repeat blocks by a parameter, so the scripts use the Python file. Both have the same ports, `ul_gain` and XML-RPC server (port 8099).
- **UEs:** all use [config/5g/ue.conf](../config/5g/ue.conf); the start script changes only the ports, srate, PRB count, IMSI, IMEI, namespace and log file on the command line. It writes `/tmp/srsran-5g/ues.txt` (number, IMSI, IP, C-RNTI per UE) for the measurement scripts, which find each UE's row in the gNB's metrics by its C-RNTI.

## Problems found and how they were fixed

### 1. The second UE became a copy of the first (srsUE bug)

In the first runs both UEs reported `Random Access Complete. c-rnti=0x4601` and the gNB saw one UE. Reading srsUE 23.11's 5G code showed why:

- `proc_ra_nr.cc` always sends **preamble 0** (`preamble_index = 0;`), although the gNB's SIB1 offers 64.
- `rrc_nr.cc` fills the RRCSetupRequest's 39-bit "random" UE identity with `rand()`, which the 5G code never seeds. Every srsUE therefore sends the **same identity**.

Two UEs started together send the same preamble in the same slot. The gNB answers one, both take the answer, and both send the same identity, so contention resolution (which compares that identity) says yes to both. Only one UE exists for the gNB; the other is a clone sharing its C-RNTI.

[config/patches/srsran4g_nr_multi_ue.patch](../config/patches/srsran4g_nr_multi_ue.patch) seeds `rand()` from the time and process ID and picks a random preamble out of the 64 (as TS 38.321 §5.1.2 says). `build_srsran4g.sh` applies it once; single-UE 4G and 5G are unaffected. After the patch:

```
UE1: Random Access Transmission: preamble_index=55 ... Random Access Complete. c-rnti=0x4602
UE2: Random Access Transmission: preamble_index=5  ... Random Access Complete. c-rnti=0x4601
```

Workarounds tried before finding the cause, and dropped: starting UE2 2 s later (different seed only if `srand` is called, which it is not in 5G), muting UE2's uplink until UE1 registered (UE2 then cloned UE1 anyway), and PRACH settings from the tutorial (`nof_ssb_per_ro`, which this gNB version rejects; 64 preambles are already the default).

### 2. The uplink overloaded the gNB

The broker adds the uplinks, and the gNB's ZMQ radio ignores `rx_gain` (see [5g_uplink_gain.md](5g_uplink_gain.md)). At `ul_gain` 0.5 the gNB showed `rsrp ovl` and lost the uplink once two UEs sent. The default is now `UL_GAIN=0.1` per UE, so even six UEs add up to 0.6 of full scale.

### 3. The first traffic after the start stalls the radio chain

In the first sweep, the very first step (1 UE, right after the 6 UEs registered) went wrong: the first ~13 pings came back together after 2.7 s, the gNB printed almost no metrics for 20 s, and then a burst of 29 Mbit/s drained the backlog. The same step in the second repetition was normal (6.5 Mbit/s, 16 ms), and so were all the later steps. All the ZMQ radios run in lockstep, so a pause anywhere stops the whole chain; the cause of this one pause is not known. `saturation_sweep_5g.sh` therefore first sends `WARMUP=20` seconds of load to all UEs, which it does not measure, and the results below have no such step.

## Results: where the cell saturates

This laptop: Intel Core Ultra 7 255H (16 threads), Ubuntu 26.04, Open5GS in Docker. `NUM_UES=6`, all six UEs registered the whole time; `saturation_sweep_5g.sh` with 6 Mbit/s UDP per active UE, 20 s per step, 2 repetitions. **Rate** is what the gNB delivered: the mean of its per-second metrics over the 20 s of the step (the queue draining afterwards does not count), including protocol headers, hence 6.5 for 6 offered. **Ping** is to the UPF (10.45.0.1), from every active UE, during the load. Raw data: [`results/5g_saturation/`](../results/5g_saturation/).

**Downlink**, all UEs at the same priority ([equal/20261210-173940](../results/5g_saturation/equal/20261210-173940/)):

| Active UEs | Offered (Mbit/s) | Delivered, total | Per UE | Ping (ms) | Jitter (ms) |
|---|---|---|---|---|---|
| 1 | 6 | 6.5 | 6.5 | 16 | 0.7 |
| 2 | 12 | 13.0 | 6.5 | 16 | 0.6 |
| 3 | 18 | 19.5 | 6.5 | 16 | 0.7 |
| 4 | 24 | 26.1 | 6.5 | 19 | 0.7 |
| 5 | 30 | 29.0 | 5.8 | 1 100 | 2.5 |
| 6 | 36 | 28.8 | 4.8 | 3 300 | 2.9 |

**Uplink**, all UEs at the same priority ([equal/20261210-174444](../results/5g_saturation/equal/20261210-174444/)):

| Active UEs | Offered | Delivered, total | Per UE | Ping (ms) | UDP loss |
|---|---|---|---|---|---|
| 1 | 6 | 6.9 | 6.9 | 16 | 0 % |
| 4 | 24 | 26.6 | 6.6 | 17 | 0 % |
| 5 | 30 | 32.3 | 6.5 | 17 | 0 % |
| 6 | 36 | 35.4 | 5.9 | 450 | 5.4 % |

- **The downlink saturates between 4 and 5 UEs, at ~29 Mbit/s.** Up to 4 UEs every UE gets what it asks for and the ping stays at 16–18 ms. With 5 the total stops growing, every UE gets the same smaller share (the scheduler is fair), and the ping jumps to ~1.1 s; with 6 to ~3.3 s.
- **Here saturation shows as delay, not loss.** The gNB queues what it cannot send (several MB per UE, the `dl_bs` column of its metrics) and loses no UDP packet in these 20 s steps, where the overload is at most 36 against ~29 Mbit/s. A ping waits behind that queue. A bigger overload does fill the queue: one UE offered 40 Mbit/s (the idle-cost runs below) lost 23 % of its UDP packets.
- **The uplink carries more** (~35 Mbit/s with 6 UEs, not yet flat) and saturates only at 6 UEs. There the UE's own queue fills (ping ~450 ms) and UDP starts to lose packets (5 %).
- **With TCP one UE already fills the cell** (about 26.5 Mbit/s DL for one UE in a short 5 s check of `measure_multi_ue.sh` with 3 UEs on this laptop; together the three got 8.8 each), so TCP cannot show a saturation point: more UEs only split the same total. That is why the sweep uses a fixed UDP rate per UE.
- **The knee is the cell, not the CPU.** During the sweeps the machine was 50–60 % busy. The busiest single thread was the gNB's radio thread at ~76 % of one core; the broker's threads were at ~15 % each (`top -H`).

## Results: one UE with a higher priority

`./scripts/qos_priority.sh 1 001010123456780` gives UE1's PDU session ARP priority level 1 (the highest) in Open5GS; the others stay at the default 8 or are set to 15 (the lowest). Open5GS sends the ARP to the gNB when the session is set up, so the UEs are restarted after the change. The gNB needs no change: its default scheduler policy (`time_qos`) is QoS-aware with `prio_enabled: true` and a proportional-fair factor of 2. Each UE with data waiting gets a weight

  priority weight × (rate it could get now) / (average rate so far)²,  priority weight = (1906 − QoS priority × ARP) / 1906

where the QoS priority of 5QI 9 is 90. UE1 at ARP 1 weighs 0.95, a UE at ARP 8 weighs 0.62 and one at ARP 15 weighs 0.29.

Downlink, same sweep as above ([prio_others8](../results/5g_saturation/prio_others8/20261210-175107/), [prio_others15](../results/5g_saturation/prio_others15/20261210-175635/)). Rate in Mbit/s / ping in ms:

| Active UEs | Equal (8, 8, …) | UE1 = 1, others = 8: UE1 | others | UE1 = 1, others = 15: UE1 | others |
|---|---|---|---|---|---|
| 4 | 6.5 / 19 | 6.5 / 20 | 6.5 / 19 | 6.5 / 18 | 6.5 / 19 |
| 5 | 5.8 / 1 100 | **6.5 / 18** | 5.7 / 1 220 | **6.5 / 16** | 5.8 / 1 140 |
| 6 | 4.8 / 3 300 | 5.7 / 1 240 | 4.6 / 3 700 | **6.5 / 17** | 4.6 / 3 760 |

- **Below the knee priority changes nothing:** every UE gets what it asks for.
- **Past the knee the premium UE keeps its rate and its delay.** With 5 UEs, UE1 still gets its 6.5 Mbit/s at 16–18 ms while the others wait over a second.
- **How much protection depends on the gap.** With the proportional-fair factor 2, two UEs that both have data waiting settle where their rates differ by the square root of their weights: √(0.95 / 0.62) = 1.24 against ARP 8, √(0.95 / 0.29) = 1.81 against ARP 15. Against ARP 8 that is enough with 5 UEs but not with 6: UE1 then gets 5.7 against 4.6 (1.23×, as predicted) and queues too. Against ARP 15, UE1 could take 1.81× the others' share, more than the 6 Mbit/s it asks for, so it stays at its rate and 17 ms even with 6 UEs.
- **The total does not change** (28.8–29.5 Mbit/s in all three runs): priority decides who gets the cell, not how much it carries.

## Results: what idle UEs cost

The sweeps above keep all six UEs registered and only change how many receive traffic. To check that the idle ones do not change the result, one UE was measured with no other UE started and with five idle UEs registered ([idle_n1](../results/5g_saturation/idle_n1/), [idle_n6](../results/5g_saturation/idle_n6/); `_full` = 40 Mbit/s offered, more than the cell carries):

| | 1 UE started | 6 UEs started, 5 idle |
|---|---|---|
| 6 Mbit/s offered: rate / ping | 6.4 / 15 ms | 6.5 / 16 ms |
| 40 Mbit/s offered: rate / ping | 29.0 / 1 576 ms | 29.0 / 1 590 ms |
| Machine CPU busy | 19–23 % | 50–54 % |

Idle UEs cost the cell nothing: the active UE gets the same rate and delay, and alone it reaches the same ~29 Mbit/s the 5 and 6 UE steps share. They only cost CPU, because every srsUE and every broker path keeps processing samples whether it sends data or not.

## Earlier results: TCP with 2 UEs (Mac)

Same Mac (Apple Silicon, Lima VM, 6 vCPU), 20 s TCP tests with iperf3. Downlink is core → UE (`-R`). Each UE has its own iperf3 server port. Two measurements: [20261209-175634](../results/5g_multi_ue/20261209-175634/) (2 runs) and [20261209-180220](../results/5g_multi_ue/20261209-180220/) (3 runs). Mean Mbit/s of the successful runs:

| | UE1 alone | UE2 alone | UE1 with UE2 | UE2 with UE1 | Sum, both |
|---|---|---|---|---|---|
| DL, measurement 1 | 22.1 | 22.2 | 10.3 | 10.3 | 20.6 |
| DL, measurement 2 | 22.6 | 21.1 | 10.9 | 11.0 | 21.9 |
| UL, measurement 1 | 20.6 | 14.2 * | 14.8 | 10.9 | 25.7 |
| UL, measurement 2 | 20.8 | 20.1 | 10.6 | 10.7 | 21.3 |

\* includes the stalled run described below.

Ping to the UPF (50 packets, both UEs idle): 0% loss, 27–32 ms average.

- **The cell is the bottleneck.** With two UEs the total stays at what one UE gets alone (~21 Mbit/s) and the scheduler splits it evenly (10.9 / 11.0 DL). One UE already uses the whole 10 MHz cell, so with 2 UEs the cell is already saturated: adding UEs splits it further rather than raising the total.
- **Fair sharing:** in every successful "both" run the two UEs were within 0.4 Mbit/s of each other.

### Stalls

In 2 of the 36 tests, traffic stopped partway (once UE2's uplink after 8 s, once both downlinks after 15 s at the same moment), and iperf3 reported `unable to receive results` or `Connection reset`. Both UEs stayed registered and the next test ran normally. Because both UEs stopped at the same instant, the cause is most likely in the shared path (the CPU-bound broker or the gNB in the VM), not in a UE. The cause is not confirmed. `summary.csv` lists these tests as `error`, and the means above leave them out.

## Limits and not done

- **Uplink with priority** was not measured; the downlink is where the scheduler's use of ARP shows clearly.
- **ARP needs a new registration.** `qos_priority.sh` changes the database; the gNB learns it when the UE sets up its session again (restart the UEs).
- **One machine.** The saturation sweeps ran on this laptop. On a slower machine (the Mac VM above) the CPU limits first: the cell gave ~21 Mbit/s there against ~28 here.
- **The startup stall** (problem 3) is avoided, not explained.
