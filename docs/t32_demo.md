# Live demo runbook (T32)

The pitch ends with a live 5G demo, on slide 17. This page says how to run it: what to set up before the pitch, what to type on stage, what the audience sees, and what to do if something fails.

The demo runs `scripts/demo.sh pitch` (the same as `demo.sh noise --internet`). It starts 5G with the GNU Radio noise channel in the radio link (`start_5g_noise.sh`). That is a 10 MHz cell, so expect ~23 Mbit/s, not the ~50 of the 20 MHz cell. The short commands in the presenter pane come from `scripts/demo_cmds.sh`.

## Before the pitch

Run these once, in a normal terminal, before the presentation starts.

| ✓ | Command | Why |
|---|---|---|
| ☐ | `powerprofilesctl set performance` | In powersave the software radio loses half its throughput (reproducibility slide) |
| ☐ | The sudo setting below | One password works in every tmux pane |
| ☐ | `systemctl is-active open5gs-amfd` | The core must say `active` |
| ☐ | `./scripts/demo.sh stop` | Nothing left running from a rehearsal |
| ☐ | Internet on the laptop | Needed for `web` |
| ☐ | Terminal full screen, large font (about 120 × 35 characters) | Readable on the projector |
| ☐ | Backup recording open | In case the demo fails |
| ☐ | `sudo -v` | Right before you present: the demo will not ask for the password again |

### One sudo password for every pane

sudo remembers a password per terminal, and each tmux pane is a new terminal, so the demo would ask again inside its panes. For the day of the pitch, make one `sudo -v` count for every terminal for 60 minutes:

```bash
echo "Defaults:$USER timestamp_type=global,timestamp_timeout=60" | sudo tee /etc/sudoers.d/demo-pitch
```
```bash
sudo chmod 440 /etc/sudoers.d/demo-pitch
```
```bash
sudo visudo -c
```

The last command must say "parsed OK". If it does not, delete the file at once (`sudo rm /etc/sudoers.d/demo-pitch`): a broken sudoers file can lock you out of sudo. Each sudo the demo runs restarts the 60 minutes. While this file is in place, anything running as you can use sudo without asking, so remove it after the pitch (see [After](#after)).

## Run the demo

```bash
./scripts/demo.sh pitch
```

It starts the network, turns on the UE's Internet access, and opens this tmux layout:

```
┌─ gNB metrics: downlink (left) | uplink (right), one row per second ───────────┐
│  pci rnti | cqi  ri  mcs  brate ... | pusch  rsrp  ri  mcs  brate ...         │
├─ presenter ───────────────────────────────┬─ channel: power and SNR ──────────┤
│ demo$ ping                                │ DL: signal … SNR off              │
│ demo$ web                                 │ UL: signal … SNR 11.0 dB          │
│ demo$ speed                               ├─ core (AMF) ──────────────────────┤
│ demo$ qos ; noise ; slices                │ Registration request              │
│ demo$ fail                                │ Authentication reject             │
└───────────────────────────────────────────┴───────────────────────────────────┘
```

- **gNB metrics:** only the gNB's once-per-second rows, with no start-up log. See [Reading the gNB pane](#reading-the-gnb-pane).
- **presenter:** type the commands here.
- **channel:** the signal power, noise power and SNR the noise channel measures in each direction.
- **core (AMF):** only the registration and reject lines.

Then type these in the presenter pane, in order:

| # | Type | Wait for | ~Time | Say |
|---|---|---|---|---|
| 1 | (the start above) | Core pane: registration; gNB rows start | 10 s | A whole 5G network starting on this laptop |
| 2 | `ping` | ~30 ms replies | 5 s | The scheduling-request wait plus ~19.5 ms fixed (latency slide) |
| 3 | `web` | Pings to google.com, then "Example Domain", HTTP 200 | 5 s | This UE is on the real Internet through our 5G network |
| 4 | `speed` | ~23 Mbit/s each second; gNB downlink MCS 28 | 10 s | A 10 MHz cell with no errors: the highest MCS |
| 5 | `qos` | A 16 s TCP download with two identical voice calls (64 kbit/s) inside it: voice A in its own QoS flow (5QI 1), voice B in the default flow (5QI 9). One line per second with the TCP rate and both jitters, then the averages. Expected from T34 (20 MHz): ~1 ms for A, ~28 ms for B | 16 s | QoS as 5G does it: the core's policy puts voice in a 5QI 1 flow, the gNB gives it its own radio bearer and serves it first, so it does not wait behind the download (T34) |
| 6 | `noise` | A TCP upload, one line per second with the SNR in force. The noise steps by itself: 8 s clean, then SNR 16, 11 and 6 dB for 10 s each, then clean again. Upload ~23 → ~19 → ~12 → ~8 → ~23 Mbit/s; uplink MCS 28 → ~25 → ~14 → ~10 → 28 | 47 s | Link adaptation: the gNB measures the SINR and picks a safer MCS, and the TCP connection keeps going |
| 7 | `slices` | The network restarts with 2 UEs: UE1 on slice 1 (10.45.x, DNN internet), UE2 on slice 2 (10.46.x, SST 3, DNN iot), capped at 5 Mbit/s. Both download at once: UE1 ~20, UE2 ~4.8 Mbit/s. The gNB pane shows two rows per second, one per UE | ~40 s? | Two UEs in one cell, each on its own slice with its own network and its own limit (T16, T26) |
| 8 | `fail` | Core pane: `Authentication failure [20]`, `Authentication reject` | ~20 s | The SIM cannot prove it holds the key: 5G-AKA rejects it |

About 3 minutes of commands and 6 or more with talking, over the 4–5 minutes the demo has. If the rehearsal runs long, drop `fail` first, then `noise`. `slices`' time is a guess until a rehearsal: the 2-UE start goes through the GNU Radio broker.

- Noise is on the uplink only. On the downlink srsUE always reports CQI 15, and the link breaks below ~9 dB SNR (T17).
- `qos` needs T34's PCC rule (`voice_qos.sh on`: downlink UDP from port 5203 goes in a 5QI 1 flow) before the UE registers. `demo.sh pitch` turns it on before starting and starts iperf3 servers on ports 5203 and 5204; `demo.sh stop` turns it off again, since other tests expect no rule. It also needs srsUE built with `srsran4g_nr_extra_drb.patch` (`build_srsran4g.sh` applies it). Voice B on port 5204 is the control: the rule does not match it. Only the downlink is classified (srsUE ignores the QoS rules), so both streams go core → UE.
- `slices` restarts the network as in `slices.sh` (`start_5g_multi_ue.sh` with the slice-2 SIM as UE2), caps all of `ogstun2` (slice 2) each way, and starts an iperf3 server on 10.46.0.1:5202. `fail` and `back` go back to one UE with the noise channel and remove the caps; so does `demo.sh stop`.
- `fail` restarts the whole network with a wrong K on the SIM and prints the core's reject as soon as it comes. Restarting only srsUE does not work (rehearsal 1): the noise channel keeps waiting for the old UE.

### Other presenter commands

| Command | What it does |
|---|---|
| `cap` | The operator caps this UE at 5 Mbit/s (`tc` on `ogstun`, T21), the same download gives ~4.8 Mbit/s, then the cap is removed. Open5GS signals the AMBR but does not enforce it |
| `noise 16`, `noise 11`, `noise 6`, `noise 3`, `noise 0`, `noise off` | Sets the uplink noise by hand, for questions |
| `back` | Restarts the network with the right key after `fail`, and turns the Internet on again |
| `timing` | How long each step took (rehearsals) |
| `quit` | Ends the demo: stops the network, removes the caps and the voice rule, removes the sudo setting (`/etc/sudoers.d/demo-pitch`) if it is there, forgets the password, and closes the layout |

## Reading the gNB pane

Each row is one second of one UE as the gNB sees it: the downlink left of the `|`, the uplink right of it.

```
 pci rnti | cqi  ri  mcs  brate   ok  nok  (%)  dl_bs | pusch  rsrp  ri  mcs  brate   ok  nok  (%)    bsr     ta  phr
   1 4601 |  15 1.0   28   954k  617    0   0%     86 |   7.5  -3.9   1   11  9.48M  987    6   0%   700k   520n  n/a
```

| Column | Meaning | In this demo |
|---|---|---|
| pci | Cell ID | Always 1 |
| rnti | The UE's temporary radio ID | Changes when the UE reconnects |
| **Downlink** (gNB → UE) | | |
| cqi | Channel quality the UE reports (0–15) | Always 15: srsUE does not measure it |
| ri | Rank (MIMO layers) | 1 |
| **mcs** | Modulation and coding (0–28) | 28 with no noise = 64-QAM |
| **brate** | Bit rate to the UE | ~23M during `speed` |
| ok / nok / (%) | Blocks received fine / failed (HARQ) / error rate | 0% with no noise |
| dl_bs | Bytes queued in the gNB for the UE | Grows during a download (RLC queue slide) |
| **Uplink** (UE → gNB) | | |
| **pusch** | SINR the gNB measures, in dB | ~43 clean, ~7 at SNR 6 dB: the noise as the gNB sees it |
| rsrp | Received power | About −4, unchanged: noise does not change the signal level |
| ri | Rank | 1 |
| **mcs** | Uplink MCS the gNB picks from the SINR | Falls step by step during `noise` |
| **brate** | Bit rate from the UE | ~23M down to ~8M during `noise` |
| ok / nok / (%) | Blocks fine / failed / error rate | Stays at 0–5%: the MCS drops so the errors stay low |
| bsr | Data the UE says it is waiting to send | High during the upload |
| ta | Timing advance | Constant: there is no distance over ZMQ |
| phr | Power headroom | n/a |

What to point at:
- **`speed`:** the left `mcs` (28) and `brate` (~23M).
- **`noise`:** on the right, `pusch` falls, so `mcs` falls, so `brate` falls, while `(%)` stays low. That is link adaptation.
- **`fail`:** the rows stop, because the UE is rejected and never gets a session. The core pane shows why.

## If something goes wrong

| Problem | Do |
|---|---|
| `web` gets no answer | `./scripts/internet.sh on` in another terminal, then `web` again |
| `fail` shows no reject within 40 s | Point at the core pane and move on |
| A pane asks for the sudo password | The sudo setting is missing or expired: type the password, or run `sudo -v` before the next try |
| The demo is stuck | `Ctrl-b d`, `./scripts/demo.sh stop`, then play the recording |

## After

| ✓ | Command |
|---|---|
| ☐ | `timing` in the presenter pane (rehearsals only) |
| ☐ | `quit` in the presenter pane: stops everything, removes the sudo setting, closes the layout |

Without the presenter pane (it was closed, or the layout is stuck): `./scripts/demo.sh stop`, then `sudo rm -f /etc/sudoers.d/demo-pitch`.

## Rehearsal timings

Every step writes when it started and ended to `/tmp/srsran-5g/demo_times.log`, and `timing` in the presenter pane adds it up.

| Step | Rehearsal 1 (15 Dec, i7-1355U, balanced profile) | Rehearsal 2 |
|---|---|---|
| start (`demo.sh` to the PDU session and Internet on) | 8.3 s | |
| ping | 4.1 s | |
| web | 0.2 s (curl could not write its temp file: fixed) | |
| speed | 9.0 s, 21–25 Mbit/s | |
| qos | (not in rehearsal 1) | |
| noise | 78 s by hand; the upload ended before `noise off`. Now one command, ~47 s | |
| slices | (not in rehearsal 1) | |
| fail | 29.8 s, no reject (UE-only restart); then `fail full` 38.7 s, rejected | |
| total, first to last mark | 9 min 9 s, with the retries and talking | |

Rehearsal 1 upload under noise (40 s, `demo_up.txt`): ~23 Mbit/s clean, ~19 at SNR 16, ~12 at 11, and 7–10 at 6 dB.
