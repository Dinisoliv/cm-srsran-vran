# Live demo runbook (T32)

The pitch ends with a live 5G demo, slide 17. This page is the script for it. The timings get filled in from rehearsals.

## Before the pitch

- Laptop plugged in, power profile on performance (`powerprofilesctl set performance`). In powersave the software radio loses half its throughput (reproducibility slide).
- Open5GS running (`systemctl is-active open5gs-amfd`), srsRAN stopped, Internet on the laptop.
- Terminal full screen with a large font. The layout below is made for about 120 × 35 characters.
- The backup recording queued in case the demo fails.

## Start

```bash
./scripts/demo.sh noise --internet
```

It starts 5G with the GNU Radio noise channel (`start_5g_noise.sh`: a 10 MHz cell, so ~25–30 Mbit/s, not the 50 of 20 MHz), turns on the UE's Internet access, and opens this tmux layout. The presenter pane asks for the sudo password once.

```
┌─ gNB metrics: downlink (left) | uplink (right), one row per second ───────────┐
│  pci rnti | cqi  ri  mcs  brate ... | pusch  rsrp  ri  mcs  brate ...         │
├─ presenter ───────────────────────────────┬─ channel: power and SNR ──────────┤
│ demo$ ping                                │ DL: signal … SNR off              │
│ demo$ web                                 │ UL: signal … SNR 11.0 dB          │
│ demo$ speed                               ├─ core (AMF) ──────────────────────┤
│ demo$ noise                               │ Registration request              │
│ demo$ fail                                │ Authentication reject             │
└───────────────────────────────────────────┴───────────────────────────────────┘
```

## Steps

| # | Type | What the audience sees | Say |
|---|---|---|---|
| 1 | (start, above) | The core pane shows the gNB, then the UE registering; gNB rows start | A whole 5G network starting on this laptop |
| 2 | `ping` | ~30 ms | The scheduling-request wait plus ~19.5 ms fixed (latency slide) |
| 3 | `web` | Pings to google.com, then `HTTP 200` and the page title of example.com | This UE is on the real Internet through our 5G network |
| 4 | `speed` | ~25–30 Mbit/s per second; gNB downlink MCS 28 | A 10 MHz cell with no errors: the highest MCS |
| 5 | `noise` | A TCP upload, one line per second with the SNR in force; the noise steps by itself: clean 8 s, then SNR 16, 11, 6 dB for 10 s each, then clean again. Upload ~23 → ~19 → ~12 → ~8 → ~23 Mbit/s; uplink MCS follows in the gNB pane | Link adaptation: the gNB measures the SINR and picks a safer MCS, and the TCP connection keeps going |
| 6 | `fail` | Core pane: `Authentication failure [20]`, `Authentication reject` | The SIM cannot prove it has the key: 5G-AKA rejects it |
| | `timing` | Each step's duration | (rehearsals only) |

Noise is on the uplink only: on the downlink srsUE always reports CQI 15, and the link breaks below ~9 dB SNR (T17).

`fail` restarts the network with a wrong K on the SIM and prints the core's reject as soon as it comes. Restarting only srsUE did not work (rehearsal 1): the noise channel keeps waiting for the old UE. `back` restarts the network with the right key. `noise 16|11|6|3|0|off` sets the noise by hand, for questions.

## Stop

`Ctrl-b d` leaves the layout, then `./scripts/demo.sh stop`.

## Rehearsal timings

Every step writes when it started and ended to `/tmp/srsran-5g/demo_times.log`; `timing` in the presenter pane sums it up. Target: about 3 minutes of machine time, 4–5 with talking.

| Step | Rehearsal 1 (15 Dec, i7-1355U, balanced profile) | Rehearsal 2 |
|---|---|---|
| start (`demo.sh` to the PDU session and Internet on) | 8.3 s | |
| ping | 4.1 s | |
| web | 0.2 s (curl could not write its temp file: fixed) | |
| speed | 9.0 s, 21–25 Mbit/s | |
| noise | 78 s by hand; the upload ended before `noise off`. Now one command, ~47 s | |
| fail | 29.8 s, no reject (UE-only restart); then `fail full` 38.7 s, rejected | |
| total, first to last mark | 9 min 9 s, with the retries and talking | |

Rehearsal 1 upload under noise (40 s, `demo_up.txt`): ~23 Mbit/s clean, ~19 at SNR 16, ~12 at 11, 7–10 at 6 dB.
