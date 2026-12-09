# 5G registration, step by step (T12)

What happens when srsUE joins the 5G SA network, read from two captures of the same run. This is the 5G version of [4g_attach.md](4g_attach.md).

| Capture | Where it was taken | What it shows |
|---|---|---|
| [`captures/5g/registration_radio_gnb_mac.pcap`](../captures/5g/registration_radio_gnb_mac.pcap) | gNB MAC layer (`pcap: mac_enable` in `config/5g/gnb.yaml`) | Radio side, UE ↔ gNB: MAC, RLC, RRC, and the NAS messages RRC carries |
| [`captures/5g/registration_core_ngap_sbi_pfcp_gtpu.pcap`](../captures/5g/registration_core_ngap_sbi_pfcp_gtpu.pcap) | `tcpdump -i lo "sctp or udp port 2152 or udp port 8805 or tcp port 7777"` | Core side: NGAP with NAS inside (gNB ↔ AMF), SBI HTTP/2 between the core functions, PFCP (SMF ↔ UPF), GTP-U user data |

Frame numbers below are **R#** for the radio capture and **C#** for the core capture. The run: `start_5g.sh`, 3 pings to `10.45.0.1`, `stop_5g.sh`. The two captures have different clocks: the radio capture starts when the gNB starts, about 4.07 s after the core capture (R6 at 40.603 s is C270 at 44.671 s).

Core addresses (Open5GS defaults, all on loopback):

| Address | Function | Role |
|---|---|---|
| 127.0.0.1 | gNB | srsRAN Project gNB (NGAP and GTP-U) |
| 127.0.0.5 | AMF | Access and Mobility: registration, NAS, talks to the gNB |
| 127.0.0.4 | SMF | Session Management: PDU sessions, controls the UPF |
| 127.0.0.7 | UPF | User Plane: forwards the UE's packets, owns `ogstun` (10.45.0.1) |
| 127.0.0.11 | AUSF | Authentication server |
| 127.0.0.12 | UDM | Subscriber data and authentication vectors |
| 127.0.0.20 | UDR | The database behind UDM and PCF (MongoDB) |
| 127.0.0.13 | PCF | Policy |
| 127.0.0.15 | BSF | Binds a session to its PCF |
| 127.0.0.10 | NRF | Directory: every function registers here at start-up |
| 127.0.0.200 | SCP | Relays every SBI request, so each one shows twice: to the SCP, then to the target |

```
 UE (srsue)               gNB                 AMF                 AUSF/UDM/UDR/PCF        SMF          UPF
    |                      |--- NG Setup ------>|                         |                  |            |   phase 0  (C13-C19)
    |<-- SIB1 -------------|                    |                         |                  |            |   phase 1  (R1-R6)
    |--- RA preamble ----->|                    |                         |                  |            |
    |<-- RA response ------|                    |                         |                  |            |
    |--- RRC Setup Req. -->|                    |                         |                  |            |
    |<-- RRC Setup --------|                    |                         |                  |            |
    |--- RRC Setup Complete + NAS Registration request (SUCI) -->|        |                  |            |   phase 2  (R6, C270)
    |                      |                    |=== 5G-AKA (SBI) =======>|                  |            |   phase 3  (C271-C317)
    |<========= NAS Authentication request / response ==========>|        |                  |            |            (R8-R11, C310-C311)
    |<========= NAS Security mode command / complete ===========>|        |                  |            |   phase 4  (R14-R15, C335-C336)
    |                      |                    |=== register UE, get subscription, policy =>|            |   phase 5  (C338-C410)
    |                      |<-- Initial Context Setup + NAS Registration accept               |            |   phase 6  (C424-C425)
    |<-- RRC Security mode, UE capability -->|  |                         |                  |            |            (R18-R25)
    |<========= NAS Registration accept ====|   |                         |                  |            |            (R28)
    |--- NAS Registration complete + PDU session establishment request -->|                  |            |   phase 7  (R31, C426)
    |                      |                    |--- create SM context (SBI) --------------->|            |   phase 8  (C430-C503)
    |                      |                    |                         |<-- SM data, policy|            |
    |                      |                    |                         |                  |-- PFCP --->|            (C500-C501)
    |                      |<-- PDU Session Resource Setup + NAS PDU session accept          |            |   phase 9  (C506)
    |<-- RRC Reconfiguration (DRB1) + PDU session accept |                |                  |            |            (R35-R36)
    |                      |--- Setup Response (gNB TEID) ->|------------>|----------------->|-- PFCP --->|            (C514-C518)
    |<== ping over DRB1 ===|========================= GTP-U tunnel ==============================>|           phase 10 (R40-R54, C580-C601)
    |                      |--- NG Reset (gNB stops) ->|                  |                  |-- PFCP --->|   phase 11 (C647-C662)
```

`<====>` = NAS, between UE and AMF. The gNB only relays it: inside RRC on the radio side, inside NGAP on the core side.

**Radio side** (filter `nr-rrc || mac-nr.rar`, R35 selected: RRC Reconfiguration carrying the PDU session establishment accept). The `No.` column gives the R# frame numbers.

![Radio-side capture in Wireshark](img/5g_registration_radio.png)

**Core side, gNB ↔ core** (filter `ngap || (pfcp && pfcp.msg_type >= 50) || gtp`, C424 selected: Initial Context Setup carrying the Registration accept). The `No.` column gives the C# frame numbers.

![Core-side capture in Wireshark: NGAP, PFCP, GTP-U](img/5g_registration_core.png)

**Core side, between the core functions** (SBI, filter `http2.headers.path && ip.dst != 127.0.0.200 && frame.time_relative > 44 && frame.time_relative < 46`, decoded as HTTP/2). Each line is one request from the SCP to the function in the Destination column; the path says which service was called.

![Core-side capture in Wireshark: SBI calls](img/5g_registration_sbi.png)

The red "User Datagram Protocol" line in the radio capture is harmless: srsRAN wraps each MAC PDU in a fake UDP header so Wireshark can find the `mac-nr` framing, and Wireshark flags that header.

**The NAS messages are readable** because Open5GS chose **5G-EA0** (null ciphering) with **128-5G-IA2** integrity (C335, R18). Messages are signed but not encrypted, so Wireshark can decode them with the `nas-5gs.null_decipher` option. The order comes from `security.ciphering_order: [NEA0, NEA1, NEA2]` in `config/5g/amf.yaml`. A real network would cipher with NEA1 or NEA2.

## Phase 0: the gNB registers with the AMF (C13–C19)

| Frame | Message | What it does |
|---|---|---|
| C13–C16 | SCTP INIT, INIT_ACK, COOKIE_ECHO, COOKIE_ACK | Opens the SCTP association for NGAP (gNB 127.0.0.1 → AMF 127.0.0.5, port 38412). Like S1AP in 4G, NGAP runs over SCTP. |
| C17 | NGAP **NGSetupRequest** | The gNB introduces itself: name `srscucp01`, gNB ID 411, PLMN 001/01, TAC 7, slice SST 1. |
| C19 | NGAP **NGSetupResponse** | The AMF accepts: name `open5gs-amf0`, GUAMI (AMF region 2, set 1), relative capacity 255. The cell is now usable. |

## Phase 1: cell broadcast, random access, and RRC connection (R1–R6)

| Frame | Message | What it does |
|---|---|---|
| R1 | RRC **SIB1** (broadcast) | The cell's ID card: PLMN 001/01, TAC 7, cell ID 0x00066c000, band n3, 106 PRB at 15 kHz (20 MHz), PRACH configuration index 1. The UE reads this before it can send anything. |
| (PHY) | RA preamble | The UE sends a preamble on PRACH. It is a physical-layer signal, so it is not in the MAC capture. |
| R2 | MAC **Random Access Response** | The gNB answers: timing advance 0, an uplink grant, and a temporary **C-RNTI = 17921 (0x4601)**, the UE's ID on the radio from now on. |
| R3 | RRC **RRCSetupRequest** | The UE identifies itself with a 39-bit **random value**, because it has no 5G-S-TMSI yet (first registration). Cause `mo-Signalling`. |
| R4 | MAC **Contention Resolution** | The gNB echoes the first bytes of R3. If two UEs picked the same preamble, only the one whose bytes match goes on. |
| R5 | RRC **RRCSetup** | Creates **SRB1** (signalling bearer, RLC AM, logical channel 1) and the MAC settings (BSR, PHR). |
| R6 | RRC **RRCSetupComplete** + NAS **Registration request** | The UE is now RRC-connected and sends its first NAS message inside RRC. |

## Phase 2: the registration request reaches the AMF (C270)

| Frame | Message | What it does |
|---|---|---|
| C270 | NGAP **InitialUEMessage** + NAS **Registration request** | The gNB forwards the NAS message and adds where the UE is: cell ID and TAC 7. Registration type: **initial registration**. Identity: **SUCI** with protection scheme **NULL** (`suci-0-001-01-0000-0-0-0123456780`). Also the UE's security capabilities (5G-EA0–3, 128-5G-IA1–3; no IA0, so integrity cannot be switched off). |

**SUCI and privacy:** in 5G the UE should never send its permanent ID (SUPI, the IMSI) in clear text. The SUCI is the SUPI encrypted with the home network's public key. Our SIM uses the NULL scheme, so the MSIN `0123456780` is visible. A real SIM uses Profile A or B (ECIES), and only the UDM can decrypt it. In 4G the same step sent the IMSI in clear in the Identity response (4G phase 3).

## Phase 3: authentication, 5G-AKA (R8–R11, C271–C317)

Unlike 4G, where the MME did all of it, the AMF asks other core functions over the SBI (HTTP/2 with JSON):

| Frame | Message | What it does |
|---|---|---|
| C271/C272 | SBI `POST /nausf-auth/v1/ue-authentications` (AMF → AUSF) | The AMF asks the AUSF to authenticate this SUCI. |
| C274/C275 | SBI `POST /nudm-ueau/.../suci-0-001-01-.../generate-auth-data` (AUSF → UDM) | The UDM turns the SUCI back into the SUPI and makes an authentication vector. |
| C277/C283 | SBI `GET /nudr-dr/.../authentication-subscription` (UDM → UDR) | The UDM reads the SIM's K, OPc, and SQN from the database (MongoDB). |
| C310 / R8 | NAS **Authentication request** | AMF → UE: **RAND** (random challenge), **AUTN** (proves the network knows K), ABBA. |
| C311 / R11 | NAS **Authentication response** | UE → AMF: **RES\*** computed from K and RAND by the SIM. |
| C312–C317 | SBI `PUT .../5g-aka-confirmation` (AMF → AUSF), `POST .../auth-events` (AUSF → UDM), `PUT .../authentication-status` (UDM → UDR) | The AMF passes RES\* to the AUSF. **The home network checks it**, not the AMF. That is a change from 4G, where the MME checked RES itself. The result is stored. |

The responses (200, 201, 204) come back on the same HTTP/2 streams.

## Phase 4: NAS security (R14–R15, C335–C336)

| Frame | Message | What it does |
|---|---|---|
| C335 / R14 | NAS **Security mode command** | AMF picks **5G-EA0** (null ciphering) and **128-5G-IA2** (AES integrity), repeats the UE's capabilities (so the UE can detect a downgrade), and asks for the **IMEISV**. Integrity protected with the new key. |
| C336 / R15 | NAS **Security mode complete** | Returns the IMEISV and, inside a NAS message container, **the full Registration request again**. The first one (C270) carried only the fields that are safe to send before security. Now the rest is sent protected. |

## Phase 5: the AMF registers the UE and reads its subscription (C338–C410)

| Frame | SBI call | What it does |
|---|---|---|
| C338, C340 | `PUT /nudm-uecm/.../registrations/amf-3gpp-access` (→ UDM → UDR) | Records "this UE is served by this AMF", so others can find it. |
| C350, C352 | `GET /nudm-sdm/v2/.../am-data` | Access and mobility subscription: allowed slices, AMBR. |
| C366, C368 | `GET .../smf-select-data` | Which DNN and slice the UE may use, for picking an SMF later. |
| C382 | `GET .../ue-context-in-smf-data` | Any existing PDU sessions (none). |
| C390 | `POST .../sdm-subscriptions` | The AMF asks to be told if the subscription changes. |
| C403, C410 | `POST /npcf-am-policy-control/v1/policies` (→ PCF → UDR) | Access and mobility policy for the UE. |

## Phase 6: context setup and registration accept (C424–C425, R18–R28)

| Frame | Message | What it does |
|---|---|---|
| C424 | NGAP **InitialContextSetupRequest** + NAS **Registration accept** | The AMF gives the gNB the UE's **security key (K_gNB, 256 bits)**, the UE's security capabilities, and the **Allowed NSSAI** (SST 1, eMBB). Inside: the Registration accept with the UE's new temporary ID **5G-GUTI**, the TAI list, and the periodic registration timer **T3512 = 540 s**. |
| R18 | RRC **SecurityModeCommand** | The gNB starts radio (AS) security from K_gNB: **nea0** ciphering, **nia2** integrity, the same choice as NAS. |
| R19 | RRC **SecurityModeComplete** | |
| R22 / R25 | RRC **UECapabilityEnquiry** / **UECapabilityInformation** | The gNB asks what the UE supports: NR band n3, PDCP options. |
| C425 | NGAP **InitialContextSetupResponse** | The gNB confirms. |
| R28 | RRC DL Information Transfer + NAS **Registration accept** | The Registration accept reaches the UE. |

## Phase 7: registration complete and PDU session request (R31, C426)

| Frame | Message | What it does |
|---|---|---|
| R31 / C426 | NAS **Registration complete** and NAS **UL NAS transport** with **PDU session establishment request** | The UE confirms the registration and, in the same radio frame, asks for a data session: PDU session ID 1, type **IPv4**, **SSC mode 1** (the IP address stays fixed), DNN **internet**. C426 also carries the gNB's **UERadioCapabilityInfoIndication** to the AMF. |
| C428 / R34 | NAS **Configuration update command** | The AMF sends the network name and the time and time zone. The UE answers with Configuration update complete (R36, C537). |

**Registration and the data session are separate in 5G.** In 4G the Attach request carried a PDN connectivity request, and the default bearer was created during the attach. In 5G the UE first registers (phases 2–6) and then asks for a PDU session (phases 7–9). A UE can be registered with no session at all.

## Phase 8: the core builds the session (C430–C503, C500–C501)

| Frame | Message | What it does |
|---|---|---|
| C430 | SBI `POST /nsmf-pdusession/v1/sm-contexts` (AMF → SMF) | The AMF forwards the PDU session request to the SMF. |
| C432, C434 | SBI `GET /nudm-sdm/v2/.../sm-data?dnn=internet` (SMF → UDM → UDR) | Session subscription: allowed session types, 5QI, AMBR. |
| C449 | SBI `POST .../sdm-subscriptions` | The SMF subscribes to changes. |
| C460, C465 | SBI `POST /npcf-smpolicycontrol/v1/sm-policies` (SMF → PCF → UDR) | Session policy (QoS, charging). |
| C482 | SBI `POST /nbsf-management/v1/pcfBindings` (PCF → BSF) | Records which PCF handles this session. |
| C500 | PFCP **Session Establishment Request** (SMF → UPF, UDP 8805) | The SMF programs the UPF: 4 **PDRs** (rules that match packets: from the access side, from the core side, and control), 3 **FARs** (what to do with them), 1 **QER** (rate limit), the UE's IP, and network instance `internet`. |
| C501 | PFCP **Session Establishment Response** | The UPF accepts and gives its uplink tunnel endpoint. |
| C503 | SBI `POST /namf-comm/v1/ue-contexts/.../n1-n2-messages` (SMF → AMF) | The SMF asks the AMF to deliver two messages: the NAS PDU session accept for the UE (N1) and the resource setup for the gNB (N2). |

PFCP is new compared with 4G: the control part (SMF) and the forwarding part (UPF) of the gateway are separate functions, and PFCP is how one tells the other what to do. srsEPC's S/P-GW did both in one process.

## Phase 9: radio and tunnel setup (C506–C518, R35–R36)

| Frame | Message | What it does |
|---|---|---|
| C506 | NGAP **PDUSessionResourceSetupRequest** + NAS **PDU session establishment accept** | To the gNB: the UPF's tunnel endpoint (**127.0.0.7, TEID 0x4354**), session type IPv4, QoS flow **QFI 1** with **5QI 9** (default, best effort). To the UE (NAS): IP address **10.45.0.2**, the default QoS rule, **Session-AMBR 1 Gbps** down and up, DNN internet. |
| R35 | RRC **RRCReconfiguration** + NAS **PDU session establishment accept** | The gNB adds **DRB1** (data radio bearer, RLC AM, logical channel 4, PDCP with 18-bit sequence numbers, SDAP mapping QFI 1, no SDAP header) and **SRB2** (logical channel 2), and passes the NAS accept to the UE. |
| R36 | RRC **RRCReconfigurationComplete** (+ NAS Configuration update complete) | The UE has the bearer. srsUE prints "PDU Session Establishment successful. IP: 10.45.0.2". |
| C514 | NGAP **PDUSessionResourceSetupResponse** | The gNB's downlink tunnel endpoint: **127.0.0.1, TEID 0x00000001**, QFI 1. |
| C515/C516 | SBI `POST /nsmf-pdusession/v1/sm-contexts/1/modify` (AMF → SMF) | Passes the gNB's endpoint to the SMF. |
| C517 / C518 | PFCP **Session Modification Request / Response** | The SMF updates the downlink FAR: send the UE's packets to 127.0.0.1, TEID 1. The tunnel now works both ways. |
| C520, C522 | SBI `PUT /nudm-uecm/.../smf-registrations/1` | The UDM records which SMF serves this session. |
| C513 | GTP-U ICMPv6 Router Solicitation | Linux sends this automatically when the UE's tunnel interface comes up. |

From Registration request to PDU session accept took about **0.3 s** on both sides (R6 40.603 → R35 40.906 s, C270 44.671 → C506 44.957 s). Most of the ~44 s that `start_5g.sh` waits is srsUE starting up and searching for the cell, not signalling.

## Phase 10: user data (R40–R54, C580–C601)

| Frame | Message | What it does |
|---|---|---|
| C580–C601 | GTP-U carrying ICMP **Echo request / reply** | The 3 pings. Each IP packet 10.45.0.2 ↔ 10.45.0.1 is wrapped in GTP-U (UDP 2152) between the gNB (127.0.0.1) and the UPF (127.0.0.7), uplink with TEID **0x4354**, the one from C506. The GTP-U header also carries **QFI 1**, which is new in 5G. |
| R40, R42, R46, R47, R51, R52 | MAC UL-SCH / DL-SCH, **LCID 4, 90 bytes** | The same pings on the radio: DRB1. 90 bytes = 84-byte IP packet + 3-byte PDCP header + 3-byte RLC header (no SDAP header). |
| R41, R44, … | **LCID 4, 3 bytes** | RLC AM status reports: the receiver acknowledging the data. |

Wireshark shows the radio data PDUs as bytes only, because it does not map logical channel 4 to a data bearer by itself. The signalling (SRB1) is decoded in full.

## Phase 11: stop (C647–C662)

| Frame | Message | What it does |
|---|---|---|
| C647 / C660 | NGAP **NGReset** / **NGResetAcknowledge** | `stop_5g.sh` stops srsUE first, then the gNB. The gNB tells the AMF to drop its UE contexts (cause radioNetwork, part of the interface). |
| C650 / C651 | PFCP **Session Modification Request / Response** | The SMF tells the UPF to stop forwarding to the gNB. The session stays in the core. |
| C661–C662 | SCTP SHUTDOWN | The gNB closes the NGAP association. |

srsUE sent no Deregistration request when it stopped: there is none in either capture, and the radio capture ends with no RRC Release. In 4G it sent a Detach request (4G phase 9). The AMF only hears about it through the gNB's NG Reset.

## What else is in the core capture

- **PFCP heartbeats** every 11 s between the SMF and the UPF (C62–C65, …). They are hidden by `pfcp.msg_type >= 50`.
- **NRF traffic** on TCP 7777 outside the registration: the functions sending heartbeats to the NRF (127.0.0.10), where they registered at start-up.
- **SCTP ABORT from 127.0.0.9:3868** (C127, C583): the SMF tries to reach a PCRF over Diameter, the 4G policy interface, and gets refused, because Open5GS's 4G services are stopped. Harmless for 5G.
- **"(retransmission)" on C426 and C537:** the gNB sent these SCTP chunks again (TSN 4 and 8, first sent in C425 and C514) about 130 ms later, bundled with new messages, because the AMF's acknowledgement had not arrived yet. Nothing was lost, and the AMF handles both copies.

## 4G attach vs. 5G registration

| | 4G (srsEPC, [4g_attach.md](4g_attach.md)) | 5G SA (Open5GS, this capture) |
|---|---|---|
| Core | One process: MME, HSS, S-GW, P-GW | Separate functions: AMF, AUSF, UDM, UDR, PCF, SMF, UPF, NRF, SCP |
| Inside the core | Internal calls (Diameter S6a in a real EPC) | HTTP/2 + JSON APIs (SBI), visible in the capture |
| First UE identity | S-TMSI/IMSI; IMSI in clear in the Identity response | SUCI in the first message (NULL scheme here, so readable) |
| Authentication | EPS-AKA; the MME checks RES | 5G-AKA; the home network (AUSF) checks RES\* |
| Data session | Default bearer set up during the attach | Separate PDU session after registration |
| Gateway control | Inside the S/P-GW | SMF programs the UPF with PFCP |
| QoS unit | EPS bearer | QoS flow (QFI), mapped to a radio bearer by SDAP |
| gNB/eNB interface | S1AP (SCTP 36412) | NGAP (SCTP 38412) |
| Stop | UE sends Detach request | No Deregistration from srsUE; gNB sends NG Reset |

## Opening the captures in Wireshark

The core capture needs two settings: decode TCP 7777 as HTTP/2 (the SBI), and decode null-ciphered NAS. In the VM or on a Linux PC:

```bash
wireshark -r captures/5g/registration_core_ngap_sbi_pfcp_gtpu.pcap \
  -d tcp.port==7777,http2 -o nas-5gs.null_decipher:TRUE
```

For the radio capture, Wireshark needs srsRAN's format: DLT 149 is a UDP header followed by Wireshark's `mac-nr` framing.

```bash
wireshark -r captures/5g/registration_radio_gnb_mac.pcap \
  -o 'uat:user_dlts:"User 2 (DLT=149)","udp","0","","0",""' \
  --enable-heuristic mac_nr_udp -o nas-5gs.null_decipher:TRUE
```

Or in the GUI: *Preferences → Protocols → DLT_USER*, add User 2 (DLT=149) with payload `udp`; *Analyze → Enabled Protocols*, enable `mac_nr_udp`; *Protocols → NAS-5GS*, enable "Try to detect and decode 5G-EA0 ciphered messages"; *Analyze → Decode As*, TCP port 7777 as HTTP2.

Useful display filters: `nr-rrc` (RRC only), `nr-rrc || mac-nr.rar`, `nas-5gs` (NAS only), `ngap`, `pfcp && pfcp.msg_type >= 50` (PFCP without heartbeats), `gtp`, `http2.headers.path` (SBI requests). *Statistics → Flow Graph* draws the sequence.

To make new captures: the gNB writes `/tmp/gnb_mac.pcap` and `/tmp/gnb_ngap.pcap` on every run (`pcap:` in `config/5g/gnb.yaml`; the NGAP file is the same as the NGAP in the core capture). The core side was captured with this command running before `start_5g.sh`:

```bash
sudo tcpdump -i lo -w <file> "sctp or udp port 2152 or udp port 8805 or tcp port 7777"
```
