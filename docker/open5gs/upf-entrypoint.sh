#!/bin/sh
# Create ogstun on the host (the UPF container uses the host network), as the Open5GS
# package does natively through systemd-networkd, then start the UPF.
set -e
ip link show ogstun >/dev/null 2>&1 || ip tuntap add name ogstun mode tun
ip addr replace 10.45.0.1/16 dev ogstun
ip -6 addr replace 2001:db8:cafe::1/48 dev ogstun 2>/dev/null || true
ip link set ogstun up
exec open5gs-upfd -c /etc/open5gs/upf.yaml
