# The radio protocol stack in the logs (T13)

[`docs/4g_attach.md`](4g_attach.md) and [`docs/5g_registration.md`](5g_registration.md) follow the signalling messages. This page goes one level down: what each radio layer (PHY, MAC, RLC, PDCP, and SDAP on 5G) does to the data, shown with lines from the srsRAN logs, and how 4G and 5G differ.

## How the logs were made

`./scripts/capture_layer_logs.sh 4g` and `... 5g`: one run each with PHY, MAC, and RRC logged at `info` and RLC, PDCP (and SDAP) at `debug`, on the base station and the UE. Each run attaches, sends 5 pings, then 3 s of TCP each way. The logs in the repo are cut after the last ping (the TCP part only repeats the same lines):

| | Base station | UE |
|---|---|---|
| 4G | [`captures/4g/layers/enb.log.gz`](../captures/4g/layers/enb.log.gz) | [`captures/4g/layers/ue.log.gz`](../captures/4g/layers/ue.log.gz) |
| 5G | [`captures/5g/layers/gnb.log.gz`](../captures/5g/layers/gnb.log.gz) | [`captures/5g/layers/ue5g.log.gz`](../captures/5g/layers/ue5g.log.gz) |

Read them with `zcat ... | less`. Lines below are shortened (date, some fields, and hex dumps removed).

## The stack at a glance

| Layer | Job | 4G in our setup | 5G in our setup |
|---|---|---|---|
| SDAP (5G only) | Maps IP flows (QoS flows, QFI) to radio bearers | — | QFI 1 → DRB1, no SDAP header |
| PDCP | Ciphering and integrity, sequence numbers, header compression, reordering | 12-bit SN on DRB1 (2-byte header) | 18-bit SN on DRB1 (3-byte header) |
| RLC | Segments packets to fit the grant; in AM, retransmits lost pieces using status reports | DRB1 in UM (no retransmission), 10-bit SN | DRB1 in AM (retransmission), 18-bit SN |
| MAC | Scheduling, HARQ, multiplexing logical channels, buffer status and scheduling requests | 1 ms subframes (TTI) | 1 ms slots at 15 kHz |
| PHY | Coding, modulation, control channels (PDCCH, PUCCH), data channels (PDSCH, PUSCH), random access | | |
| RRC | Configures all of the above for each UE, over SRB0/1/2 | | |

## One ping through the stack

The 84-byte ICMP echo reply arrives from the core and goes down the eNB's stack, all within the same millisecond, and is sent 4 ms later (`tti_tx_dl=3153`). eNB log, 4G:

```
14.844386 [GTPU] Rx S1-U SDU, 127.0.1.100:0x1 > DL, rnti=0x46, n_bytes=84, IPv4 172.16.0.1 > 172.16.0.2
14.844393 [PDCP] Cipher encrypt input: COUNT: 0, Bearer ID: 1, Direction Downlink
14.844394 [PDCP] TX DRB1 PDU, SN=0, integrity=tx/rx, encryption=tx/rx
14.844397 [RLC ] DRB1: Tx SDU (86 B, tx_sdu_queue_len=1)
14.844958 [MAC ] [3149] SCHED: DL tx rnti=0x46, pid=0, mask=0x10000, n_rtx=0, cfi=1, tbs=105, tti_tx_dl=3153
14.844972 [RLC ] DRB1: MAC opportunity - 103 bytes
14.844978 [RLC ] DRB1: Tx PDU SN=0 (88 B)
14.844987 [MAC ] [3149] 0x46 DL LCID=3 len=88
14.845022 [PHY1] [3149] PDCCH: rnti=0x46, f=1, cce=7, L=0, pid=0, mcs={15}, ndi={0}, tti_tx_dl=3153
14.845051 [PHY1] [3149] PDSCH: rnti=0x46, nof_prb=3, nof_re=450, tbs={105}, mod={4}, rv={0}, tti_tx_dl=3153
```

- **PDCP** numbers the packet (SN=0) and ciphers it with a COUNT built from that number: 84 → 86 bytes.
- **RLC** queues it; when MAC offers room (103 bytes), it adds its own header (SN=0): 86 → 88 bytes.
- **MAC** has scheduled the UE (`SCHED: DL tx`, HARQ process `pid=0`) and puts the RLC PDU on logical channel 3 (DRB1).
- **PHY** sends the grant on the PDCCH (DCI format 1) and the data on the PDSCH: 3 PRBs, 16-QAM (`mod=4`), a 105-byte transport block.

The UE does the reverse (`PDSCH ... crc={OK}` → `DL LCID=3 len=88` → `RLC Rx data PDU SN=0` → `PDCP Rx PDU SN=0` → `GW RX PDU`), in 0.2 ms.

In 5G the same packet also passes SDAP, and the headers are bigger. gNB log, uplink ping request:

```
01.756285 [MAC ] UL rnti=0x4601 subPDUs: [lcid=4: len=90, SBSR: lcg=2 bs=8, PAD: len=449]
01.756289 [RLC ] DRB1 UL: RX PDU. pdu_len=90 dc=data p=1 si=full sn=2
01.756291 [RLC ] DRB1 UL: Status report requested via polling bit.
01.756295 [RLC ] DRB1 UL: RX SDU. sn=2 sdu_len=87
01.756326 [PDCP] DRB1 UL: RX PDU. type=data pdu_len=87 sn=2 count=2
01.756333 [PDCP] DRB1 UL: Security passed. count=2
01.756337 [SDAP] psi=1 QFI=1 DRB1 UL: RX SDU. QFI=1 sdu_len=84
01.756574 [RLC ] DRB1 DL: TX status PDU. pdu_len=3 grant_len=5
```

| Bytes on DRB1 | IP | + SDAP | + PDCP | + RLC |
|---|---|---|---|---|
| 4G | 84 | — | 86 (12-bit SN) | 88 (UM, 10-bit SN) |
| 5G | 84 | 84 (no header) | 87 (18-bit SN) | 90 (AM, 18-bit SN) |

The UE set the RLC poll bit (`p=1`), so the gNB answers with an RLC status report (`TX status PDU`) that acknowledges SN 2. 4G's data bearer uses RLC UM, which has no status reports: a lost piece is not retransmitted by RLC (MAC's HARQ still retransmits failed transport blocks).

## Layer by layer

### PHY

Each line is one channel in one subframe or slot. The number in brackets is the TTI (4G) or slot.

```
4G eNB  [ 822] PRACH: preamble=41, offset=0.0 us, peak2avg=839.0
4G eNB  [3157] PUSCH: rnti=0x46, rb=(2,2), tbs=15, mod=2, crc=OK, snr=117.8 dB, ta=0.0 us, cfo=-0.0 hz
4G eNB  [3161] PUCCH: rnti=0x46, f=2, snr=111.8 dB, cqi=15
5G gNB  [49.4] PRACH: detected_preambles=[{idx=0 ta=0.00us detection_metric=289.2}]
5G gNB  [324.0] PUCCH: rnti=0x4601 format=1 symb=[0, 14) sr=yes sinr=15.4dB
5G gNB  [324.8] PUSCH: rnti=0x4601 h_id=0 prb=[0, 6) symb=[0, 14) mod=64QAM tbs=544 crc=OK sinr=42.7dB
5G gNB  [325.2] PDSCH: rnti=0x4601 h_id=3 k1=4 prb=[0, 2) symb=[1, 14) mod=64QAM tbs=153
```

- **PRACH**: the UE's random-access preamble, the first thing the base station hears from it. `ta=0`: no propagation delay over ZMQ.
- **PUCCH**: uplink control. Format 2 carries the CQI report (15, the best), format 1 a scheduling request (`sr=yes`) or HARQ ACK.
- **PDSCH / PUSCH**: data, with PRBs, symbols, modulation, and transport block size. `crc=OK` means the block decoded; the base station then sends an ACK (4G: on the PHICH, `PHICH: hi=1`).
- **SNR**: 4G shows ~110–118 dB, 5G 42 dB on PUSCH. Both mean "no noise": the ZMQ link is a perfect channel (`docs/4g_gain_sweep.md`).
- 5G data starts at symbol 1 (`symb=[1, 14)`): symbol 0 holds the PDCCH. This is part of why the 5G downlink carries less per slot (`docs/t15_radio_experiments.md`).

### MAC

```
4G eNB  [ 822] SCHED: RAR, ra-rnti=2, rbgs=[0, 1), dci=(2,0), msg3 grants=[{c-rnti=0x46, rba=102, mcs=0}]
4G eNB  [3157] SCHED: DL adaptive link: rnti=0x46, cqi=15, last_mcs=15
4G eNB  [3157] SCHED: UL adaptive link: rnti=0x46, snr_estim=111.42, last_mcs=8
4G UE   [3144] UL PHR: ph=30.0 LCID=3 len=88 LBSR: b=0 0 1 0
5G gNB  [324.8] Slot decisions: UL: ue=0 rnti=0x4601 h_id=0 ss_id=2 rb=[0..6) newtx=true tbs=544 k2=4
5G gNB  [325.2] Slot decisions: DL: ue=0 c-rnti=0x4601 h_id=3 ss_id=2 rb=[0..2) k1=4 newtx=true tbs=153
```

- **Scheduling**: every TTI or slot the scheduler picks which UE gets which PRBs, and at which MCS (link adaptation from the CQI and the uplink SNR).
- **HARQ**: each transport block uses a HARQ process (`pid`, `h_id`); failed blocks are retransmitted (`n_rtx`, `rv`). None failed in these runs: the channel has no noise.
- **Timing**: 4G sends a grant 4 ms before the data. 5G makes this configurable: `k2=4` (uplink grant to PUSCH) and `k1=4` (PDSCH to its HARQ ACK).
- **BSR and PHR**: the UE tells the scheduler how much it has queued (buffer status report, `LBSR`/`SBSR`) and how much transmit power it has left (`PHR`).
- **Random access**: the RAR (random access response) answers the PRACH with a temporary ID (`c-rnti=0x46`) and a first uplink grant for the UE's first message (msg3).

### RLC

```
4G eNB  SRB1: AM LTE configured - t_poll_retx=45, max_retx_thresh=4, t_reordering=35
4G eNB  DRB1: configured in Unacknowledged Mode - t_reordering=45 ms, rx_sn_field_length=10 bits
4G eNB  Tx status PDU - SRB1: ACK_SN = 1, N_nack = 0
5G gNB  SRB0 DL: RLC TM created.
5G gNB  DRB1 DL: RLC AM configured. tx_sn_size=18 t_poll_retx=100 max_retx=32 poll_pdu=16
5G UE   DRB1: [Data PDU, P=1, SI=full, SN_SIZE=18 bits, SN=2, SO=0]
```

Three modes: **TM** (transparent, no header: SRB0, the first RRC messages), **UM** (sequence numbers and reassembly, no retransmission), **AM** (also status reports and retransmission). Signalling bearers use AM in both. The data bearer is **UM in 4G** (set for QCI 7 in `config/4g/rb.conf`) **and AM in 5G** (the gNB's default for 5QI 9), so 5G's RLC also recovers lost data, at the cost of status reports (`TX status PDU`). `SI=full` means the packet fit in one piece; with smaller grants RLC splits it into segments (`SO` = segment offset).

### PDCP

```
4G eNB  Add DRB1 (lcid=3, sn_len=12bits)
4G eNB  Configuring security with 128-EIA2 and EEA0
4G eNB  TX DRB1 PDU, SN=0, integrity=tx/rx, encryption=tx/rx
5G gNB  DRB1 DL: PDCP configured. rb_type=DRB rlc_mode=AM sn_size=18 discard_timer=infinity
5G gNB  SRB1 UL: Security configured: NIA2 (on) NEA0 (on) domain=RRC
5G UE   TX DRB1 PDU (87B), HFN=0, SN=2, integrity=none, encryption=tx/rx
```

- **Security**: PDCP ciphers and integrity-protects. Both cores choose **EEA0 / NEA0, the null cipher**: "encryption" is on but leaves the data readable, so the captures in T11 and T12 can be read without keys. Integrity uses EIA2 / NIA2 (AES) on signalling; data bearers have no integrity (`integrity=none` on the 5G UE).
- **Sequence numbers and COUNT**: the SN (plus the HFN, which counts SN wrap-arounds) forms the COUNT that feeds the cipher, and lets the receiver reorder and drop duplicates.

### SDAP (5G only)

```
5G gNB  ue=0 psi=1: Mapping QFI=1 DRB1 default_drb=true hdr_ul=absent hdr_dl=absent
5G gNB  ue=0 psi=1 QFI=1 DRB1 UL: RX SDU. QFI=1 sdu_len=84
```

5G QoS works per flow (QFI) inside a PDU session, not per bearer as in 4G. SDAP maps each flow to a radio bearer. With one flow and one bearer there is nothing to tell apart, so no SDAP header is added (`hdr_ul=absent`).

### RRC

RRC configures every layer above for each UE: the RLC modes and timers, the PDCP sequence-number sizes and security, the PUCCH resources for CQI and scheduling requests. The log lines `Allocated SR resources`, `Allocated CQI resources`, `SRB1: AM LTE configured`, and `PDCP configured` all follow from the RRC reconfiguration message described in T11 and T12.

## What sets the ping time: the scheduling request

The UE may only send data when the base station grants it uplink resources. With nothing granted, it must first send a scheduling request (SR) on the PUCCH, and it may only do so at its SR opportunities: **every 20 ms** in both setups (`period = 20` in `config/4g/rr.conf`; `sr_period_ms` defaults to 20 in the gNB). The 4G UE log for one ping:

```
14.811785 [GW  ] TX PDU                                       ping request from the app
14.812454 [MAC ] [3117] SR: Signalling PHY sr_counter=1
14.833990 [PHY0] [3136] PUCCH: tti_tx=3140, f=1, sr=yes       next SR opportunity, 22 ms later
14.843102 [PHY0] [3144] PDCCH: f=0, riv=402, mcs=22            uplink grant
14.843365 [PHY0] [3144] PUSCH: tti_tx=3148, tbs=517, mod=4     ping request sent
14.853436 [PHY1] [3153] PDSCH: tbs={105}, mod={4}, crc={OK}    ping reply received
14.853561 [GW  ] RX PDU
```

Round trip per ping from the UE logs, split into the wait for the SR opportunity and the rest:

| Ping | 4G total | 4G SR wait | 4G rest | 5G total | 5G SR wait | 5G rest |
|---|---|---|---|---|---|---|
| 1 | 41.8 | 22.2 | 19.6 | 26.1 | 6.4 | 19.7 |
| 2 | 36.9 | 17.3 | 19.6 | 36.6 | 16.8 | 19.8 |
| 3 | 32.2 | 12.6 | 19.6 | 20.8 | 2.2 | 18.6 |
| 4 | 25.5 | 6.1 | 19.4 | 30.0 | 10.3 | 19.7 |
| 5 | 19.8 | 0.5 | 19.3 | 37.4 | 17.7 | 19.7 |

All in ms. **Every ping is ~19.5 ms plus the wait for the next SR opportunity**, which is anywhere from 0 to 20 ms. That explains the ping numbers of all the baselines: minimum ~19 ms, average ~30 ms, maximum ~40–45 ms, the same on 4G and 5G. The fixed 19.5 ms is the SR → grant → PUSCH → core → PDSCH chain, with 4 ms between steps, at the pace of the ZMQ radio.

### Check: a 5 ms SR period

If this is right, a shorter SR period should lower the average and the maximum but not the minimum. We set it to 5 ms on both networks (4G: a copy of `rr.conf` with `period = 5`, passed with `ENB_ARGS="--enb_files.rr_config=..."`; 5G: `GNB_ARGS="cell_cfg pucch --sr_period_ms 5"`), and sent 100 pings at 0.2 s to the core-side server. The 20 ms rows are the T15 runs with the same cells (`results/t15/20261209-175506`, 4g_bw10 and 5g_bw20).

| Ping (ms) | 4G, SR 20 ms | 4G, SR 5 ms | 5G, SR 20 ms | 5G, SR 5 ms |
|---|---|---|---|---|
| Min | 20.0 | 19.8 | 19.6 | 19.3 |
| Avg | 30.0 | 23.3 | 30.0 | 24.5 |
| Max | 41.0 | 37.2 | 40.3 | 67.4 |
| Mdev | 6.5 | 2.6 | 6.1 | 5.7 |

The model predicts 19.5 ms plus an average wait of half the period: 29.5 ms at 20 ms and 22 ms at 5 ms. The measured averages match within 1.5–2.5 ms; the minimum stays at ~19.5 ms and the spread shrinks on 4G. A few slower pings remain (the 5G maximum of 67 ms is a single outlier, which also raises its mdev). So the SR period is confirmed as the main cause of the ~30 ms ping, and the ~19.5 ms that remains is the floor of this setup. `config/` still uses 20 ms, so all other results use the default.

## 4G vs. 5G in these logs

| | 4G | 5G |
|---|---|---|
| Time unit | 1 ms subframe | 1 ms slot (15 kHz); shorter with wider subcarriers |
| Grant timing | fixed 4 ms | configurable `k1`, `k2` (4 here) |
| QoS | per bearer | per flow (QFI), mapped by SDAP |
| Data bearer RLC | UM, 10-bit SN | AM, 18-bit SN |
| PDCP SN on DRB | 12 bits | 18 bits |
| DCI formats | 0, 1 (and 1A for random access) | fallback 0_0 / 1_0 only (srsUE) |
| Ciphering | EEA0 (null) | NEA0 (null) |
