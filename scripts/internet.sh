#!/usr/bin/env bash
# T33: Internet access for the UEs, for the demo. Measurements do not need it: they stay on the core-side server.
# Usage: ./scripts/internet.sh on       after start_4g.sh / start_5g.sh / start_5g_multi_ue.sh: every UE namespace
#                                       (ue1, ue2, ...) gets a default route and DNS, the host forwards and NATs
#                                       the UE subnets to its own uplink
#        ./scripts/internet.sh off      removes exactly what "on" added (stop_4g.sh and stop_5g.sh call it)
#        ./scripts/internet.sh status   what is set up now
#        DNS="<servers>"                resolvers for the UEs (default: the host's upstream DNS servers)
# Then, from a UE:  sudo ip netns exec ue1 curl -sS https://example.com
#
# Works with any core: the UE subnet comes from the route in the UE namespace, and the core-side interface from
# the host's route back to the UE (ogstun for Open5GS 4G and 5G, srs_spgw_sgi for srsEPC, upfgtp for free5GC).
# What "on" adds is listed in $STATE, so "off" deletes only that and restores net.ipv4.ip_forward.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

MODE="${1:?usage: $0 <on|off|status>}"
STATE=/run/srsran-internet.state
host_dns() {   # the host's upstream DNS servers (not a local stub such as systemd-resolved's 127.0.0.53)
  local servers=""
  command -v resolvectl >/dev/null && servers=$(resolvectl dns 2>/dev/null | sed 's/^[^:]*://' | tr ' ' '\n' |
                                                 grep -E '^[0-9]+(\.[0-9]+){3}$' | grep -v '^127\.' | sort -u)
  [ -n "$servers" ] || servers=$(awk '$1 == "nameserver" && $2 ~ /^[0-9.]+$/ && $2 !~ /^127\./ {print $2}' /etc/resolv.conf)
  # Some networks block public resolvers, so these are only the fallback.
  echo ${servers:-8.8.8.8 1.1.1.1}
}
DNS="${DNS:-$(host_dns)}"
TAG=srsran-t33   # comment on every iptables rule this script adds

ue_namespaces() { sudo ip netns list | awk '{print $1}' | grep -E '^ue[0-9]+$' | sort -V || true; }

ipt() {   # table, rule args...: add the rule once and record it, so "off" can delete it
  local table=$1; shift
  local chain=$1; shift
  if ! sudo iptables -w -t "$table" -C "$chain" "$@" -m comment --comment "$TAG" 2>/dev/null; then
    # FORWARD rules go first: Docker sets FORWARD's policy to DROP and appends its own chains.
    if [ "$chain" = FORWARD ]; then sudo iptables -w -t "$table" -I "$chain" 1 "$@" -m comment --comment "$TAG"
    else sudo iptables -w -t "$table" -A "$chain" "$@" -m comment --comment "$TAG"; fi
    echo "ipt $table $chain $*" | sudo tee -a "$STATE" >/dev/null
  fi
}

case "$MODE" in
on)
  command -v iptables >/dev/null || { echo "iptables is missing (Fedora: sudo dnf install iptables-nft)" >&2; exit 1; }
  mapfile -t NS < <(ue_namespaces)
  [ "${#NS[@]}" -gt 0 ] || { echo "No UE namespace (ue1, ...). Start the network first." >&2; exit 1; }
  [ -e "$STATE" ] || echo "ip_forward $(cat /proc/sys/net/ipv4/ip_forward)" | sudo tee "$STATE" >/dev/null
  sudo sysctl -qw net.ipv4.ip_forward=1
  UPLINK=$(ip -o route get 1.1.1.1 | grep -oP 'dev \K\S+') || { echo "The host has no route to the Internet." >&2; exit 1; }

  for ns in "${NS[@]}"; do
    subnet= ue_ip=
    # The UE's subnet as its namespace sees it, e.g. "10.45.0.0/16 dev tun_srsue ... src 10.45.0.2"
    read -r subnet ue_ip < <(sudo ip netns exec "$ns" ip -o -4 route show dev tun_srsue proto kernel 2>/dev/null |
                              awk '{for (i = 1; i < NF; i++) if ($i == "src") print $1, $(i + 1)}' | head -1) || true
    if [ -z "${subnet:-}" ]; then echo "$ns: no UE attached in it, skipped" >&2; continue; fi
    core_if=$(ip -o route get "$ue_ip" | grep -oP 'dev \K\S+')

    # Host: forward the UE subnet to the uplink and back, and hide it behind the host's address.
    ipt nat POSTROUTING -s "$subnet" ! -o "$core_if" -j MASQUERADE
    ipt filter FORWARD -i "$core_if" -s "$subnet" -j ACCEPT
    ipt filter FORWARD -o "$core_if" -d "$subnet" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    # firewalld (Fedora) drops forwarded packets from an interface in no zone: put the core's interface in
    # "trusted" for this boot only (runtime, not --permanent).
    if systemctl is-active --quiet firewalld && [ -z "$(sudo firewall-cmd --get-zone-of-interface="$core_if" 2>/dev/null)" ]; then
      sudo firewall-cmd -q --zone=trusted --add-interface="$core_if"
      echo "firewalld $core_if" | sudo tee -a "$STATE" >/dev/null
    fi

    # UE: a default route through the radio link, and DNS. "ip netns exec" mounts the files in /etc/netns/<ns>/
    # over /etc. nsswitch.conf "hosts: files dns" makes lookups use those servers over the UE's link, not a
    # host resolver (systemd-resolved) reached through a socket outside the namespace.
    sudo ip netns exec "$ns" ip route replace default dev tun_srsue
    sudo mkdir -p "/etc/netns/$ns"
    printf 'nameserver %s\n' $DNS | sudo tee "/etc/netns/$ns/resolv.conf" >/dev/null
    sed -E 's/^hosts:.*/hosts:      files dns/' /etc/nsswitch.conf | sudo tee "/etc/netns/$ns/nsswitch.conf" >/dev/null
    grep -qx "netns $ns" "$STATE" || echo "netns $ns" | sudo tee -a "$STATE" >/dev/null
    echo "$ns ($ue_ip): Internet via $core_if -> $UPLINK (NAT), DNS $DNS"
  done
  echo "Try: sudo ip netns exec ${NS[0]} curl -sS -o /dev/null -w '%{http_code} %{time_total}s\\n' https://example.com"
  ;;
off)
  [ -e "$STATE" ] || exit 0
  # Undo in reverse order of the record.
  tac "$STATE" | while read -r kind a b rest; do
    case "$kind" in
      ipt)       read -ra args <<< "$rest"
                 sudo iptables -w -t "$a" -D "$b" "${args[@]}" -m comment --comment "$TAG" 2>/dev/null || true ;;
      firewalld) sudo firewall-cmd -q --zone=trusted --remove-interface="$a" 2>/dev/null || true ;;
      netns)     sudo ip netns exec "$a" ip route del default 2>/dev/null || true
                 sudo rm -rf "/etc/netns/$a" ;;
      ip_forward) sudo sysctl -qw net.ipv4.ip_forward="$a" ;;
    esac
  done
  sudo rm -f "$STATE"
  echo "Internet access for the UEs removed."
  ;;
status)
  if [ -e "$STATE" ]; then echo "On. Added by internet.sh:"; sed 's/^/  /' "$STATE"; else echo "Off."; fi
  sudo iptables -w -S FORWARD | grep -- "$TAG" || true
  sudo iptables -w -t nat -S POSTROUTING | grep -- "$TAG" || true
  for ns in $(ue_namespaces); do echo "$ns: $(sudo ip netns exec "$ns" ip route show default)"; done
  ;;
*) echo "usage: $0 <on|off|status>" >&2; exit 1 ;;
esac
