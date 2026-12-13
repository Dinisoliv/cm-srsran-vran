# Internet access for the UE (T33)

For the demo, a UE can open a real web page: its traffic crosses the simulated radio link and the core, then leaves through the host's own Internet connection. Measurements do not use this. They stay on the local core-side server (10.45.0.1 or 172.16.0.1), so outside networks cannot affect them.

## Running it

```bash
./scripts/demo.sh 5g --internet        # demo layout; the UE shells suggest: curl -sI https://example.com
./scripts/demo.sh stop                 # also removes the Internet access

./scripts/start_5g.sh && ./scripts/internet.sh on      # by hand: also start_4g.sh, start_5g_multi_ue.sh, CORE=free5gc
sudo ip netns exec ue1 curl -sS -o /dev/null -w '%{http_code} %{time_total}s\n' https://example.com
./scripts/internet.sh status
./scripts/stop_5g.sh                   # stop_4g.sh and stop_5g.sh run "internet.sh off"
```

## What it changes

`internet.sh on` finds each UE namespace (`ue1`, `ue2`, …) with an attached UE. It reads the UE's subnet from the route in that namespace, and the core-side interface from the host's route back to the UE's address. Then:

| Where | What | Why |
|---|---|---|
| Host | `net.ipv4.ip_forward=1` | The host routes packets between the core's interface and its uplink |
| Host, `iptables -t nat` | `MASQUERADE` for the UE subnet, except back out the core's interface | The UE subnets (10.45.0.0/16, 172.16.0.0/24, 10.60.0.0/16) are private; replies must come back to the host |
| Host, `iptables FORWARD` | Accept from the core's interface, and replies back to it (`RELATED,ESTABLISHED`) | Docker sets the `FORWARD` policy to DROP; nothing from outside can open a connection to a UE |
| Host, firewalld | The core's interface in zone `trusted`, runtime only | firewalld drops forwarded packets from an interface in no zone |
| UE namespace | `default dev tun_srsue` | srsUE only adds the route to its own subnet |
| UE namespace | `/etc/netns/ueN/resolv.conf` and `nsswitch.conf` (`hosts: files dns`) | `ip netns exec` mounts them over `/etc`, so name lookups go to the DNS servers over the UE's link, not to the host's systemd-resolved through its socket |

Each iptables rule carries the comment `srsran-t33`. Everything that `on` adds is recorded in `/run/srsran-internet.state`, and `off` removes exactly that, in reverse order, and restores `ip_forward`'s old value. The route to the core-side server does not change, so `measure.sh` works the same with or without Internet access.

The DNS servers default to the host's upstream servers (from `resolvectl`, or `/etc/resolv.conf` if it is not a local stub). Public resolvers are only the fallback, because some networks block them: the Wi-Fi network used here drops DNS to 8.8.8.8 even from the host. Set `DNS="<servers>"` to choose others.

## Results

13 Dec 2026, reference PC (i7-12700H, Fedora 42, Wi-Fi uplink, Open5GS in Docker), one fetch of `https://example.com` from the UE:

| Network | Core-side interface | HTTP status | Fetch time |
|---|---|---|---|
| 5G, Open5GS | `ogstun` | 200 | 0.46 s |
| 5G, 2 UEs (`start_5g_multi_ue.sh`) | `ogstun` | 200, 200 | 0.19 s, 0.25 s |
| 5G, free5GC | `upfgtp` | 200 | 0.19 s |
| 4G, srsEPC | `srs_spgw_sgi` | 200 | 0.19 s |

Ping from the UE to 1.1.1.1: 41 ms on 5G and 40 ms on 4G (avg), against ~29 ms to the local core-side server. The rest is the Wi-Fi and the Internet path. In the demo layout, `curl -sI https://example.com` in the UE shell prints `HTTP/2 200`.

After `off` (and after the stop scripts), the host's `FORWARD` and `nat` chains, `ip_forward`, the firewalld zones and the UE namespaces are as they were before.

## Limits

- IPv4 only. The UEs get no IPv6 address here.
- Only the demo uses it. A web page's load time depends on the Internet path, so web tests (T20, `web_service.sh`) keep their local server.
- Tested with `curl`, not with a browser. A browser started inside the UE namespace would need the user's display session.
