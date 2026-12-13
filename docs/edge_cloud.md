# Edge vs. cloud: the same server further away (T25)

Where the server sits matters as much as the radio. With multi-access edge computing (MEC) the operator runs it next to the core, a few milliseconds from the UE; a cloud data centre can be tens of milliseconds further. Here the T20 server ([web_video.md](web_video.md)) stays on the core, and `tc netem` adds delay to every packet towards the UE, so each round trip grows as if the server had moved away.

## Method

```bash
./scripts/start_5g.sh
./scripts/edge_cloud.sh 5g_20mhz                          # DELAYS="0 10 25 50 100" by default
./scripts/stop_5g.sh
```

For each added delay, `edge_cloud.sh` sets `tc qdisc replace dev ogstun root netem delay <d>ms limit 10000` and runs `measure_web.sh` (20 pings, then 10 runs of page load, video start and whole video). It removes the delay on exit. Only the downlink side of `ogstun` is delayed, so the round trip grows by `d`; the radio is unchanged. 4G on srsEPC would use `DEV=srs_spgw_sgi`.

5G at 20 MHz, Mac (Apple Silicon) with the Lima VM. Run [`results/edge_cloud/5g_20mhz/20261210-180153`](../results/edge_cloud/5g_20mhz/20261210-180153/summary.csv).

## Results

Medians of 10 runs:

| Added delay | Ping (ms) | Page load (2.1 MB) | Video start | Whole 30 s video | Stand-in for |
|---|---|---|---|---|---|
| +0 ms | 28 | 0.52 s | 0.24 s | 1.8 s | Edge (server next to the core) |
| +10 ms | 39 | 0.71 s | 0.41 s | 2.1 s | Cloud in the same country |
| +25 ms | 52 | 0.86 s | 0.57 s | 2.7 s | Cloud in a neighbouring country |
| +50 ms | 83 | 1.33 s | 0.82 s | 3.5 s | Cloud elsewhere in Europe |
| +100 ms | 129 | 2.92 s | 1.38 s | 6.1 s | Cloud on another continent |

- **Delay costs more than bandwidth here.** Going from edge to +100 ms makes the page 5.6× slower (0.52 → 2.92 s). In T20, halving the 5G bandwidth (20 → 10 MHz) made it only 1.5× slower.
- **Every round trip counts several times.** A page needs a TCP handshake, then `index.html`, then its files, and TCP grows its window one round trip at a time. So +100 ms of round trip adds 2.4 s to the page, not 0.1 s.
- **Video start-up follows the delay closely** (0.24 → 1.38 s): it is two requests (playlist, then the first segment), each waiting a round trip or more.
- The ping column grows by close to the added delay (28 → 129 ms for +100), as expected.

### Stalls at high delay

At +50 and +100 ms, 8 of the 20 runs had a page or video download that stalled for 9 s to 290 s (in `times.csv`) before finishing; there were none at +0 to +25 ms. The medians above are not affected (they are the middle run), but the min–max range is. The lengths fit TCP's retransmission timer doubling after a loss (1 + 2 + 4 + … + 128 s ≈ 255 s). The cause of the losses is not confirmed: either the same link stalls seen with two UEs (T16, [5g_multi_ue.md](5g_multi_ue.md)), or bigger bursts at high delay overflowing a buffer in the gNB.

## 4G and 5G on one PC (13 Dec)

The runs above are 5G on the Mac VM. To compare 4G and 5G under the same conditions, both were repeated natively, one after the other, on one PC (Ubuntu 24.04, i7-1355U): 4G at 10 MHz on srsEPC ([`4g_10mhz/20261213-152312`](../results/edge_cloud/4g_10mhz/20261213-152312/summary.csv)), 5G at 20 MHz on Open5GS ([`5g_20mhz/20261213-153057`](../results/edge_cloud/5g_20mhz/20261213-153057/summary.csv)). `./scripts/edge_cloud.sh 4g_10mhz` picks `srs_spgw_sgi` and 172.16.0.1 by itself. Medians of 10 runs:

| Added delay | 4G page load | 5G page load | 4G video start | 5G video start |
|---|---|---|---|---|
| +0 ms | 0.78 s | 0.56 s | 0.32 s | 0.22 s |
| +10 ms | 0.94 s | 0.73 s | 0.53 s | 0.50 s |
| +25 ms | 1.15 s | 0.95 s | 0.53 s | 0.64 s |
| +50 ms | 1.84 s | 1.39 s | 0.95 s | 0.96 s |
| +100 ms | 2.26 s | 2.00 s | 1.24 s | 1.21 s |

- **Delay hurts both networks alike.** From edge to +100 ms the page gets 2.9× slower on 4G and 3.6× on 5G; video start goes up 3.8× and 5.6×.
- **5G loads the page faster at every delay** (twice the cell), but less so as the delay grows: 28% faster at +0 ms, 12% at +100 ms. The bandwidth saves about the same 0.2–0.45 s, while the waiting adds over a second to both.
- **Video start is the same on both** from +10 ms on: two short requests, so it is all round trips.
- **No stalls on this PC.** None of the 100 downloads at +50/+100 ms took over 9 s, except one whole-video download on 4G (9.1 s). The stalls in the Mac run above were not seen natively, so they are more likely a property of that VM than of the delay.

## Not done

- The cause of the stalls in the Mac VM run.
