# UDP at fixed rates, UDP vs TCP services, and CPU use (T18)

How the 4G and 5G setups carry UDP at a fixed rate (jitter, loss), what a TCP download does to a voice-like and a video-like UDP stream next to it, and how much CPU each part of the system uses.

## Method

`./scripts/measure.sh` (4G) and `SERVER_IP=10.45.0.1 ./scripts/measure.sh 5g`, with the default tests (`TESTS="ping tcp udp mix"`), 3 runs of each test:

- `udp`: `iperf3 -u -b <rate>` for 10 s at 5, 15 and 30 Mbit/s, downlink (core → UE, `-R`) and uplink.
- `mix`, downlink only. Two UDP streams:
  - voice: 64 kbit/s in 160-byte packets, 50 per second, like G.711;
  - video: 5 Mbit/s.

  Each stream runs 16 s on its own, then 16 s inside a 20 s TCP download (`iperf3 -R` on a second port, started 2 s earlier).
- CPU: before and after every iperf3 run, the script reads `/proc/stat` and each process's `utime + stime`. Process numbers are % of one core. The total is % of the whole machine (20 threads).

Runs [`results/4g/20261210-111629`](../results/4g/20261210-111629/summary.csv) and [`results/5g/20261210-112740`](../results/5g/20261210-112740/summary.csv): i7-12700H, Fedora 42, no VM, tuned profile `throughput-performance`, 10 MHz 4G cell and 20 MHz 5G cell as in `config/`. The TCP results match the earlier baselines on this PC: 4G 32.5 / 20.0 Mbit/s and 5G 53.7 / 66.3 Mbit/s (downlink / uplink).

Jitter is iperf3's: the smoothed variation of the packets' transit time (RFC 3550), measured at the receiver. The numbers below are means over the 3 runs.

## UDP at fixed rates

| Rate | 4G DL received / jitter / loss | 4G UL | 5G DL | 5G UL |
|---|---|---|---|---|
| 5 Mbit/s | 5.0 / 0.37 ms / 0% | 5.0 / 2.66 ms / 0% | 5.0 / 0.57 ms / 0% | 5.0 / 3.24 ms / 0% |
| 15 Mbit/s | 15.0 / 0.49 ms / 0% | 15.0 / 0.58 ms / 0% | 15.0 / 0.54 ms / 0% | 15.0 / 1.47 ms / 0% |
| 30 Mbit/s | 30.0 / 0.50 ms / 0% | **20.4 / 0.54 ms / 31%** | 30.0 / 0.58 ms / 0% | 30.0 / 0.58 ms / 0% |

- Below the link's capacity, UDP gets through with no loss and less than 1 ms of jitter downlink.
- 4G uplink at 30 Mbit/s is above the 4G uplink capacity (TCP UL is 20 Mbit/s; 64-QAM is off for the uplink, see `docs/t15_radio_experiments.md`). UDP has no congestion control, so the sender keeps sending at 30 Mbit/s: 20.4 Mbit/s arrives and 31% is dropped. TCP would slow down instead.
- Uplink jitter is highest at the *lowest* rate: 2.7 ms (4G) and 3.2 ms (5G) at 5 Mbit/s, ~0.6 ms at 30 Mbit/s. The likely reason is that, at a low rate, the UE's buffer often empties. It then has to ask for an uplink grant again with a scheduling request, which waits for the next SR opportunity (see the ping model in T13). At a high rate the buffer never empties, so the scheduler keeps granting every slot. This explanation was not tested further.

## A UDP stream next to a TCP download (downlink)

| Stream | 4G jitter alone → with TCP | 4G loss with TCP | 5G jitter alone → with TCP | 5G loss with TCP |
|---|---|---|---|---|
| Voice, 64 kbit/s | 0.60 → **10.1 ms** | 0.08% | 0.52 → **28.6 ms** | 0% |
| Video, 5 Mbit/s | 0.41 → 2.6 ms | 0.30% | 0.72 → 7.1 ms | 0% |

TCP download next to the stream: 4G 28.7 (video) and 32.7 (voice) Mbit/s, about the same as alone (32.5). 5G 48.4 and 50.1 Mbit/s, compared with 53.7 alone.

- The TCP download fills the queues on the path to the UE: `ogstun` and the RLC buffer in the eNB/gNB. Every UDP packet then waits behind TCP data, and the wait changes as TCP's window grows and shrinks. The voice stream's jitter grows about 17× on 4G and 55× on 5G. Voice packets do not get lost, but with a typical 30–50 ms playout buffer, 28 ms of jitter on 5G is already a problem.
- 5G is hit harder than 4G. The likely reason is that `start_5g.sh` sets the `ogstun` queue to 5000 packets (`docs/5g_uplink_gain.md`). It removed TCP's drops but lets TCP build a longer queue: bufferbloat. On 4G, srsEPC's SGi interface was left at its default queue. Comparing the two queue lengths directly was not done. **Update (12 Dec):** the queue is not `ogstun` but the gNB's RLC queue: T29 showed the same jitter on free5GC, which has no core-side queue, and limiting the RLC queue to 256 KB cut the voice jitter from 27.7 to 3.8 ms ([rlc_queue.md](rlc_queue.md)).
- The video stream's jitter grows less than the voice stream's, and in one 5G run it reached 15.5 ms. Its rate is a tenth of the link, so it holds a bigger share of the queue than voice does.
- Nothing in this setup gives voice priority over the download: all traffic is on one default bearer / QoS flow. T21 (QoS cap) and T26 (slices) look at separating the two.

## CPU use

Mean % of one core while each kind of test ran. The total is % of the whole machine (20 threads).

**The total includes more than the network.** It is the whole machine, so it also counts iperf3 itself, the kernel's packet handling, and anything else running. A check on a 12-thread Ubuntu PC (`REPS=1`, 4G) found 1.5–1.7 cores that none of the listed processes used during the UDP and mix tests: a 64 kbit/s voice stream on its own showed 2.7 cores in total but only 1.0 core in srsenb, srsue and srsepc together. The cause is iperf3's UDP sender, which busy-waits to hold a fixed rate. `measure.sh` now also records `cpu_iperf3_pct` (the core-side iperf3 servers only, so it shows the sender in downlink tests): in a UDP downlink run it was 98% of a core at 5, 15 and 30 Mbit/s alike, against 1–3% for the server receiving the uplink. The runs below do not have this column. Compare the per-process columns, not the total.

| Test | 4G srsenb | 4G srsue | 4G srsepc | 4G total | 5G gnb | 5G srsue | 5G open5gs-upfd | 5G total |
|---|---|---|---|---|---|---|---|---|
| TCP | 61 | 73 | 4.0 | 15.6 | 178 | 161 | 5.6 | 19.7 |
| UDP | 49 | 56 | 3.5 | 13.8 | 157 | 87 | 2.1 | 18.5 |
| Mix | 41 | 56 | 2.6 | 7.3 | 163 | 119 | 2.6 | 23.3 |

- The radio side uses nearly all the CPU: the eNB/gNB and the UE, which run the PHY over ZMQ in software. The core is almost free. srsEPC uses 3–4% of a core, the Open5GS UPF 2–6%, and the AMF and SMF 0%.
- The 5G gNB uses about 3× the CPU of the 4G eNB (1.6–1.8 cores against 0.4–0.6), and srsUE in 5G mode about 2×. The 5G cell is twice as wide (20 against 10 MHz, 23.04 against 11.52 MHz sample rate). Even in the UDP test, which includes the 5 Mbit/s runs, the gNB stays at 1.6 cores: its cost depends more on the cell than on the traffic.
- This is why the CPU profile matters: in `powersave`, a short 4G test gave a third of the throughput (11.5 instead of 32.5 Mbit/s TCP downlink). `meta.txt` records the profile in every run.

## Reproduce

```bash
./scripts/start_4g.sh && ./scripts/measure.sh 4g                         # ~11 min
./scripts/start_5g.sh && SERVER_IP=10.45.0.1 ./scripts/measure.sh 5g     # ~11 min
```

`UDP_RATES`, `UDP_DURATION`, `MIX_VIDEO_RATE` and `TESTS` change the tests (see the header of `scripts/measure.sh`).
