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
│ demo$ up ; noise 16 ; noise 11 ; …        │ Registration request              │
│ demo$ fail                                │ Authentication reject             │
└───────────────────────────────────────────┴───────────────────────────────────┘
```

## Steps

| # | Type | What the audience sees | Say |
|---|---|---|---|
| 1 | (start, above) | The core pane shows the gNB, then the UE registering; gNB rows start | A whole 5G network starting on this laptop |
| 2 | `ping` | ~30 ms | The scheduling-request wait plus ~19.5 ms fixed (latency slide) |
| 3 | `web` | `HTTP 200` and the page title of example.com | This UE is on the real Internet through our 5G network |
| 4 | `speed` | ~25–30 Mbit/s per second; gNB downlink MCS 28 | A 10 MHz cell with no errors: the highest MCS |
| 5 | `up`, then `noise 16`, `noise 11`, `noise 6`, `noise off`, ~10 s apart (`noise off` also stops the upload) | Uplink MCS 28 → ~25 → ~14 → ~10 → 28, the rate falling and coming back | Link adaptation: the gNB measures the SINR and picks a safer MCS |
| 6 | `fail` | Core pane: `Authentication failure [20]`, `Authentication reject` | The SIM cannot prove it has the key: 5G-AKA rejects it |
| | `timing` | Each step's duration | (rehearsals only) |

Noise is on the uplink only: on the downlink srsUE always reports CQI 15, and the link breaks below ~9 dB SNR (T17).

`fail` restarts the network with a wrong K on the SIM and returns as soon as the core rejects it. `fail ue` restarts only the UE against the running gNB; in the first rehearsal that UE never reached the core, so it is not the default. `back` brings the network back with the right key.

## Stop

`Ctrl-b d` leaves the layout, then `./scripts/demo.sh stop`.

## Rehearsal timings

Every step writes when it started and ended to `/tmp/srsran-5g/demo_times.log`; `timing` in the presenter pane sums it up. Target: about 3 minutes of machine time, 4–5 with talking.

| Step | Rehearsal 1 (15 Dec, Ubuntu laptop, balanced profile) | Rehearsal 2 |
|---|---|---|
| start | 8.3 s | |
| ping | 4.1 s | |
| web | 0.2 s (the page loaded; the script then failed to save it, fixed) | |
| speed | 9.0 s, 21–25 Mbit/s | |
| noise (`up` to `noise off`) | 78 s | |
| fail | 29.8 s with `fail ue`, no reject; 38.7 s with the full restart, rejected | |
| total | — (stopped to debug) | |

Rehearsal 1, what changed after it:
- The upload ran for 40 s, but `noise off` came 78 s after `up`, so `noise 6` and `noise off` had no traffic to show. The upload now runs until `noise off`.
- Uplink with noise: 21–24 Mbit/s clean, 11–15 at SNR ~16 dB, 7–11 at ~11 dB.
- The full restart spent 25 s waiting for a PDU session that never comes; `fail` now returns at the reject.
