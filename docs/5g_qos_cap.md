# QoS cap: subscriber AMBR in Open5GS (T21)

Can the core limit one subscriber's bit rate? Open5GS stores an AMBR (Aggregate Maximum Bit Rate) per subscriber and sends it to the gNB, but in this setup nothing enforces it. Shaping on the core's `ogstun` interface with `tc` does.

## How to use it

```bash
./scripts/qos_cap.sh 10             # AMBR 10 Mbit/s each way in Open5GS (applies at the next registration)
./scripts/qos_cap.sh show
./scripts/qos_cap.sh off            # back to 1 Gbit/s, the default from configure_open5gs.sh

./scripts/qos_cap.sh tc 10          # enforce 10 Mbit/s each way on ogstun for the UE in netns ue1
./scripts/qos_cap.sh tc off
```

`qos_cap.sh <Mbps>` sets both AMBRs that Open5GS keeps for a subscriber: the **UE-AMBR** (all of the UE's sessions together) and the **session AMBR** (one PDU session). `qos_cap.sh tc <Mbps>` works on the UPF's tunnel interface, for one UE's IP:

- **Downlink** (core → UE leaves through `ogstun`): an `htb` token bucket sends the UE's packets through a class limited to the rate. Packets wait in the queue, so TCP sees no losses.
- **Uplink** (UE → core arrives on `ogstun`): an ingress policer drops packets above the rate. Linux cannot queue incoming packets, so TCP finds the rate through losses (the retransmits below).

`tc` prints `quantum of class 10099 is big` when it sets up the unlimited default class. That is a warning about the 10 Gbit/s class, not an error.

## The AMBR is signalled but not enforced

With the AMBR at 10 Mbit/s, the gNB's NGAP capture (`/tmp/gnb_ngap.pcap`, link type USER 5 = DLT 152) shows the value in the Initial Context Setup:

```
uEAggregateMaximumBitRateDL: 10000000bits/s
uEAggregateMaximumBitRateUL: 10000000bits/s
pDUSessionAggregateMaximumBitRateDL: 10000000bits/s
pDUSessionAggregateMaximumBitRateUL: 10000000bits/s
```

```bash
tshark -r /tmp/gnb_ngap.pcap -o 'uat:user_dlts:"User 5 (DLT=152)","ngap","0","","0",""' -V | grep -i BitRate
```

The UE still gets the full rate (table below). Neither the Open5GS 2.8 UPF nor the srsRAN Project gNB limits traffic to the AMBR they receive, so on this setup the AMBR is information only.

## Results

5G, 20 MHz, one UE, Mac (Apple Silicon) with the Lima VM. `measure.sh`: 50 pings, then 2 × 15 s TCP each way. Raw data in [`results/5g_qos_cap/`](../results/5g_qos_cap/).

| Case | TCP DL (Mbit/s) | TCP UL (Mbit/s) | UL retransmits per run | Ping avg (ms) |
|---|---|---|---|---|
| No cap | 49.9 | 47.8 | ~20 | 28.5 |
| AMBR 10 in Open5GS only | 51.2 | 49.4 | ~19 | 27.8 |
| `tc` at 10 Mbit/s | 9.6 | 8.9 | ~330 | 28.7 |
| `tc` at 5 Mbit/s | 4.8 | 4.8 | ~210 | 28.9 |

- **AMBR alone changes nothing**: same throughput as no cap.
- **`tc` holds the cap closely**: 96% of the rate downlink and 89–97% uplink (TCP headers and the policer's drops cost the rest).
- **Downlink shaping is clean** (0 retransmits, packets queue). **Uplink policing drops**, so TCP retransmits rise 10–15×.
- **Latency at rest is unchanged** (28–29 ms): the cap only matters when the UE sends faster than the rate.

## Limits

- `tc` caps one IP, not one IMSI: after a new registration the UE may get another address, so run `qos_cap.sh tc` again. It is also not tied to the AMBR value in Open5GS: the two are set separately.
- 4G (srsEPC) is not covered; `tc` on its SGi interface (`srs_spgw_sgi`) would work the same way.
