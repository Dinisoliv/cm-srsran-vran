# 5G with two UEs in one cell (T16)

Two srsUEs register to the same gNB at the same time, each with its own SIM, IP and network namespace, and share the cell. With both pushing traffic, each gets about half of what one UE gets alone.

## Setup

```bash
./scripts/configure_open5gs.sh          # once: adds the second SIM (EXTRA_IMSIS in config/5g/subscriber.env)
./scripts/build_srsran4g.sh             # once: rebuilds srsUE with config/patches/srsran4g_nr_multi_ue.patch
./scripts/start_5g_multi_ue.sh          # ~80 s: prints one "PDU Session Establishment successful" per UE
./scripts/measure_multi_ue.sh           # ~6 min: ping, then each UE alone and both together, DL and UL
./scripts/stop_5g.sh
```

```
gNB tx :2000 ──► broker ──► :2100 UE1 rx (netns ue1)     gNB rx :2001 ◄── broker: UE1 + UE2 ◄── :2101 UE1 tx
                       └──► :2200 UE2 rx (netns ue2)                                         ◄── :2201 UE2 tx
```

- **Cell:** [config/5g/gnb_multi_ue.yaml](../config/5g/gnb_multi_ue.yaml), 10 MHz (52 PRB, 11.52 Msps) as in srsRAN's multi-UE tutorial, instead of 20 MHz, to keep the CPU load of three radios plus the broker down. `coreset0_index: 6` puts the SSB at ARFCN 368410; the automatic choice (367930) was not found by srsUE.
- **Broker:** [gnuradio/multi_ue_broker.grc](../gnuradio/multi_ue_broker.grc), headless. It copies the downlink to both UEs and adds the two uplinks (each scaled by `ul_gain`) into the gNB's receive port. `start_5g_multi_ue.sh` compiles it with `grcc` and starts it after the gNB and both UEs, as the tutorial does.
- **UEs:** both use [config/5g/ue.conf](../config/5g/ue.conf); the start script changes only the ports, srate, PRB count, IMSI, IMEI, namespace and log file on the command line.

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

The broker adds two uplinks, and the gNB's ZMQ radio ignores `rx_gain` (see [5g_uplink_gain.md](5g_uplink_gain.md)). At `ul_gain` 0.5 the gNB showed `rsrp ovl` and lost the uplink once both UEs sent. The default is now `UL_GAIN=0.1`, set through the broker's XML-RPC server on port 8099.

## Results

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

## Not done

- More than 2 UEs (the T16 goal "as the number of UEs grows"): add ports `23x0` and a third SIM in the broker and start script. With one UE already filling the cell, more UEs should only split it further, but CPU load in the VM may limit this first.
- Latency under load (ping while iperf3 runs).
