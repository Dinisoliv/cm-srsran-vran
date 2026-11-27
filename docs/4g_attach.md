# 4G attach, step by step (T11)

What happens when srsUE joins the network, read from two captures of the same run:

| Capture | Where it was taken | What it shows |
|---|---|---|
| [`captures/4g/attach_radio_enb_mac.pcap`](../captures/4g/attach_radio_enb_mac.pcap) | eNB MAC layer (srsENB `[pcap]`) | Radio side, UE ↔ eNB: MAC, RLC, RRC, and the NAS messages RRC carries |
| [`captures/4g/attach_core_s1ap_gtpu.pcap`](../captures/4g/attach_core_s1ap_gtpu.pcap) | `tcpdump -i lo "sctp or udp port 2152"` | Core side, eNB ↔ EPC: SCTP, S1AP with NAS inside, GTP-U user data |

Frame numbers below are **R#** for the radio capture and **C#** for the core capture. The run: start the network, 3 pings, stop (which detaches the UE).

```
 UE (srsue)                 eNB (srsenb)                   EPC (srsepc: MME + HSS + S/P-GW)
    |                            |---- S1 Setup ---------------->|   phase 0  (C1-C8)
    |--- RA preamble ----------->|                               |   phase 1  (R1-R4)
    |<-- RA response ------------|                               |
    |--- RRC Conn. Request ----->|                               |
    |<-- RRC Conn. Setup --------|                               |
    |--- RRC Setup Complete + NAS Attach Request --------------->|   phase 2  (R4, C9)
    |<========== NAS Identity request / response ==============>|   phase 3  (R6-R7, C10-C11)
    |<========== NAS Authentication request / response ========>|   phase 4  (R8-R9, C12-C13)
    |<========== NAS Security mode command / complete ==========>|   phase 5  (R11-R12, C14-C15)
    |                            |<--- Initial Context Setup ----|   phase 6  (C16)
    |<-- RRC Security mode ----->|      (+ NAS Attach Accept)    |            (R14-R15)
    |<-- UE capability --------->|---- UE capability info ----->|            (R17-R18, C17)
    |<-- RRC Reconfiguration ----|                               |            (R19)
    |    (+ NAS Attach Accept)   |                               |
    |--- NAS Attach Complete ------------------------------------>|   phase 7  (R20, C20)
    |<== ping over the data bearer ==|==== GTP-U tunnel =========>|   phase 8  (C22-C28)
    |--- NAS Detach Request ------------------------------------->|   phase 9  (R38, C29-C31)
    |<-- RRC Connection Release -|                               |            (R40)
```

`<====>` = NAS, between UE and MME. The eNB only relays it: inside RRC on the radio side, inside S1AP on the core side.

**Radio side** (filter `lte_rrc || mac-lte.rar`, R19 selected: RRC Reconfiguration carrying the Attach accept). The `No.` column gives the R# frame numbers used below.

![Radio-side capture in Wireshark](img/4g_attach_radio.png)

**Core side** (filter `s1ap || gtp`, C16 selected: Initial Context Setup carrying the Attach accept). The `No.` column gives the C# frame numbers.

![Core-side capture in Wireshark](img/4g_attach_core.png)

The red "User Datagram Protocol" line in the radio capture is harmless: srsRAN wraps each MAC PDU in a fake UDP header so Wireshark can find the `mac-lte` framing, and Wireshark flags that header.

## Phase 0: the eNB registers with the core (C1–C8)

| Frame | Message | What it does |
|---|---|---|
| C1–C4 | SCTP INIT, INIT_ACK, COOKIE_ECHO, COOKIE_ACK | Opens the SCTP association that carries S1AP (eNB 127.0.1.1 → MME 127.0.1.100, port 36412). SCTP, not TCP, is the 3GPP transport for S1AP. |
| C5 | S1AP **S1SetupRequest** | eNB introduces itself: name `srsenb01`, eNB ID 0x19b, PLMN 001/01, TAC 7. |
| C7 | S1AP **S1SetupResponse** | MME accepts. The cell is now usable. |

## Phase 1: random access and RRC connection (R1–R4)

| Frame | Message | What it does |
|---|---|---|
| (PHY) | RA preamble | The UE sends a preamble on PRACH. It is a physical-layer signal, so it is not in the MAC capture. |
| R1 | MAC **Random Access Response** | eNB answers: timing advance 0, an uplink grant, and a temporary **C-RNTI = 70**, the UE's ID on the radio from now on. |
| R2 | RRC **RRCConnectionRequest** (UL-CCCH) | UE identifies itself with its **S-TMSI** (the temporary ID it kept from the last session) and cause `mo-Data`. |
| R3 | RRC **RRCConnectionSetup** (DL-CCCH) | eNB creates **SRB1**, the signalling radio bearer used for the rest of the attach. |
| R4 | RRC **RRCConnectionSetupComplete** (UL-DCCH) | Carries the first NAS message: **Attach request + PDN connectivity request**. |

## Phase 2: the attach request reaches the core (C9)

| Frame | Message | What it does |
|---|---|---|
| C9 | S1AP **InitialUEMessage** → NAS **Attach request**, **PDN connectivity request** | The eNB forwards the NAS message and gives the UE an S1AP ID (ENB-UE-S1AP-ID 1). EPS attach, PDN type IPv4. The UE identifies itself with its **old GUTI** (M-TMSI 0xe6852064). |

## Phase 3: identification (R6–R7, C10–C11)

The MME restarted since the UE's last session, so it does not know that GUTI. It asks for the permanent identity.

| Frame | Message | What it does |
|---|---|---|
| C10 / R6 | NAS **Identity request** | MME → UE: "send your IMSI". |
| C11 / R7 | NAS **Identity response** | **IMSI 001010123456780** (MCC 001, MNC 01: the test network). This is `ue2` in `config/4g/user_db.csv`. |

## Phase 4: authentication, EPS-AKA (R8–R9, C12–C13)

| Frame | Message | What it does |
|---|---|---|
| C12 / R8 | NAS **Authentication request** | The HSS used the subscriber's secret key K and OPc (from `user_db.csv`) with the Milenage algorithm to compute a challenge: **RAND** `2c79…114d` and **AUTN** `2178…ac95`. |
| C13 / R9 | NAS **Authentication response** | The UE's SIM (`[usim]` in `ue.conf`, same K and OPc) checks AUTN, which proves the **network** is genuine, then computes **RES** `8b7da0599d3e2330`. The MME compares it with the expected value, which proves the **UE** is genuine. |

Authentication goes both ways, and the key K never crosses the network. Both sides also derive the session keys (K_ASME and the keys under it) from it.

## Phase 5: NAS security (R11–R12, C14–C15)

| Frame | Message | What it does |
|---|---|---|
| C14 / R11 | NAS **Security mode command** | MME picks the algorithms for NAS: integrity **128-EIA1** (SNOW 3G), ciphering **EEA0**. |
| C15 / R12 | NAS **Security mode complete** | UE confirms. From here NAS messages are integrity-protected. |

**EEA0 is the null cipher**: messages are protected against tampering but not encrypted. This is why Wireshark can read every message after this point. It comes from `encryption_algo = EEA0` in `config/4g/epc.conf`.

## Phase 6: setting up the context and the bearer (C16–C17, R14–R19)

| Frame | Message | What it does |
|---|---|---|
| C16 | S1AP **InitialContextSetupRequest** + NAS **Attach accept**, **Activate default EPS bearer context request** | MME → eNB: create a context for this UE with an E-RAB (ID 5, **QCI 7**) and the S-GW end of the user-plane tunnel (**TEID 1 at 127.0.1.100**). Inside, for the UE: IP address **172.16.0.2**, APN **srsapn**, and a **new GUTI** (M-TMSI 0x9f213f22). |
| R14–R15 | RRC **SecurityModeCommand / Complete** | Radio-side (AS) security between UE and eNB: integrity **EIA2** (AES), ciphering **EEA0**. This is a second security layer, separate from the NAS one in phase 5. |
| R17–R18, C17 | RRC **UECapabilityEnquiry / Information**, S1AP **UECapabilityInfoIndication** | The UE reports what it supports (UE category 4, band 7). The eNB passes it to the MME so it doesn't have to ask again. |
| R19 | RRC **RRCConnectionReconfiguration** + NAS **Attach accept** | eNB sets up **SRB2** and the data bearer **DRB1** (EPS bearer 5, logical channel 3, RLC unacknowledged mode), and delivers the Attach accept. |

## Phase 7: attach complete (R20, C20–C21)

| Frame | Message | What it does |
|---|---|---|
| R20 / C20 | NAS **Attach complete** + **Activate default EPS bearer context accept**, S1AP **InitialContextSetupResponse** | The UE confirms. The eNB tells the MME its end of the tunnel (**TEID 1 at 127.0.1.1**). Both tunnel ends are now known. |
| C21 / R24 | NAS **EMM information** | Network name: "Software Radio Systems RAN". |

On the core side the attach takes about 310 ms, from C9 to C20.

## Phase 8: user data over GTP-U (C18, C22–C28)

| Frame | Message | What it does |
|---|---|---|
| C22–C28 | GTP-U carrying ICMP **Echo request / reply** | The 3 pings. Each IP packet 172.16.0.2 ↔ 172.16.0.1 is wrapped in GTP-U (UDP 2152) between eNB 127.0.1.1 and S-GW 127.0.1.100, with the TEIDs agreed in C16 and C20. On the radio side they travel on DRB1. |
| C18 | GTP-U carrying ICMPv6 Router Solicitation | Linux sends this automatically when the UE's `tun_srsue` interface comes up. |

## Phase 9: detach (R38–R40, C29–C35)

| Frame | Message | What it does |
|---|---|---|
| R38 / C29 | NAS **Detach request** (switch-off) | Sent by srsUE when `stop_4g.sh` stops it. "Switch-off" means the UE won't wait for an answer. |
| C30–C31 | S1AP **UEContextReleaseCommand / Complete** | MME tells the eNB to drop the UE's context. |
| R40 | RRC **RRCConnectionRelease** | eNB releases the radio connection. |
| C33–C35 | SCTP SHUTDOWN | srsENB stops and closes the S1 association. |

## Opening the captures in Wireshark

The core capture opens directly. For the radio capture, Wireshark needs to know srsRAN's format: DLT 149 is a UDP header followed by Wireshark's `mac-lte` framing. In the VM:

```bash
wireshark -r captures/4g/attach_radio_enb_mac.pcap \
  -o 'uat:user_dlts:"User 2 (DLT=149)","udp","0","","0",""' \
  --enable-heuristic mac_lte_udp \
  -o mac-lte.attempt_rrc_decode:TRUE -o rlc-lte.call_pdcp_for_srb:TRUE
```

Or in the GUI: *Preferences → Protocols → DLT_USER*, add User 2 (DLT=149) with payload `udp`. Then *Analyze → Enabled Protocols*, enable `mac_lte_udp`. Then under *Protocols → MAC-LTE* enable "Attempt to decode BCH, PCH and CCCH data using LTE RRC dissector", and under *RLC-LTE* enable "Call PDCP dissector for SRB PDUs".

Useful display filters: `lte_rrc` (RRC only), `lte_rrc || mac-lte.rar` (RRC plus the random access response), `nas-eps` (NAS only), `s1ap`, `gtp`. *Statistics → Flow Graph* draws the sequence.

To make new captures: srsENB writes `/tmp/enb_mac.pcap` and `/tmp/enb_s1ap.pcap` on every run (`[pcap]` in `config/4g/enb.conf`), and the core side was captured with `sudo tcpdump -i lo -w <file> "sctp or udp port 2152"` running before `start_4g.sh`.
