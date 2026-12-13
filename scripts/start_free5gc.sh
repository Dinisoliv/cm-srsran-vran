#!/usr/bin/env bash
# T29: run free5GC (built by install_free5gc.sh) as the 5G core, in place of Open5GS.
# Usage: ./scripts/start_free5gc.sh   then CORE=free5gc ./scripts/start_5g.sh; stop with ./scripts/stop_free5gc.sh
# Config: config/free5gc/ (PLMN 001/01, TAC 7, SST 1 with no SD, so config/5g/ stays as it is).
# Logs: /tmp/free5gc/<nf>.log (override with FREE5GC_RUN_DIR).
# Addresses: AMF NGAP 127.0.0.18:38412, UPF N3 127.0.0.8, SBI on port 8000 (plain HTTP/2), UEs in 10.60.0.0/16,
# iperf3 server 10.60.255.254 (on a dummy interface: free5GC has no ogstun with an address).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/free5gc"
FREE5GC_SRC="${FREE5GC_SRC:-$HOME/free5gc}"
RUN_DIR="${FREE5GC_RUN_DIR:-/tmp/free5gc}"
SERVER_IP=10.60.255.254
SERVER_DEV=f5gc-srv
# Started in this order: NRF first, as the others register with it. The UPF goes before all of them, so it is
# ready when the SMF sets up PFCP. The webconsole backend serves the API that configure_free5gc.sh uses.
NFS="nrf amf smf udr pcf udm nssf ausf chf nef"

if pgrep -x "upf|${NFS// /|}|webconsole" >/dev/null; then
  echo "free5GC is already running; stop it with ./scripts/stop_free5gc.sh" >&2
  exit 1
fi
for b in upf $NFS; do
  [ -x "$FREE5GC_SRC/bin/$b" ] || { echo "$FREE5GC_SRC/bin/$b not found. Run ./scripts/install_free5gc.sh" >&2; exit 1; }
done

# MongoDB: native (mongosh on the host) or the open5gs-mongodb container (install_open5gs_docker.sh).
mongo_eval() {
  if command -v mongosh >/dev/null; then mongosh --quiet free5gc --eval "$1"
  else docker exec open5gs-mongodb mongosh --quiet free5gc --eval "$1"; fi
}
mongo_eval 'db.runCommand({ ping: 1 }).ok' 2>/dev/null | grep -qx 1 ||
  { echo "MongoDB is not answering on 127.0.0.1:27017" >&2; exit 1; }

sudo -v
mkdir -p "$RUN_DIR"
rm -f "$RUN_DIR"/*.log "$RUN_DIR"/*.out

# Stop Open5GS (keeping its MongoDB): the PFCP and GTP-U binds clash (Open5GS HSS is 127.0.0.8, free5GC's UPF),
# and a second core would skew the CPU numbers. stop_free5gc.sh starts again what is listed here.
# A start that failed after this point left Open5GS stopped; keep its list so stop_free5gc.sh still restarts it.
if [ -s "$RUN_DIR/open5gs_stopped" ] && ! systemctl is-active --quiet open5gs-amfd; then
  mv "$RUN_DIR/open5gs_stopped" "$RUN_DIR/open5gs_stopped.prev"
fi
: > "$RUN_DIR/open5gs_stopped"
[ -f "$RUN_DIR/open5gs_stopped.prev" ] && mv "$RUN_DIR/open5gs_stopped.prev" "$RUN_DIR/open5gs_stopped"
mapfile -t units < <(systemctl list-units --state=active --plain --no-legend 'open5gs-*' | awk '{print $1}')
if [ "${#units[@]}" -gt 0 ]; then
  sudo systemctl stop "${units[@]}"
  echo "systemd ${units[*]}" >> "$RUN_DIR/open5gs_stopped"
fi
if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
  mapfile -t ctrs < <(docker ps --format '{{.Names}}' --filter name='^open5gs-' | grep -vx open5gs-mongodb || true)
  if [ "${#ctrs[@]}" -gt 0 ]; then
    docker stop "${ctrs[@]}" >/dev/null
    echo "docker ${ctrs[*]}" >> "$RUN_DIR/open5gs_stopped"
  fi
fi
[ -s "$RUN_DIR/open5gs_stopped" ] && echo "Stopped Open5GS: $(cut -d' ' -f2- "$RUN_DIR/open5gs_stopped" | tr '\n' ' ')"

# The UPF forwards user traffic in the kernel, through gtp5g (install_free5gc.sh gtp5g).
sudo modprobe gtp5g || { echo "Cannot load gtp5g. Run ./scripts/install_free5gc.sh gtp5g" >&2; exit 1; }
# As free5GC's run.sh: forget NF registrations and subscriptions left by the last run.
mongo_eval 'for (const c of ["NfProfile", "applicationData.influenceData.subsToNotify", "applicationData.subsToNotify",
  "policyData.subsToNotify", "exposureData.subsToNotify"]) db.getCollection(c).drop()' >/dev/null

cd "$FREE5GC_SRC"    # the NFs read cert/ relative to the working directory
export GIN_MODE=release
start() {    # name, command...: run in background, detached from this shell; output in $RUN_DIR/<name>.out
  local name=$1; shift
  setsid nohup "$@" > "$RUN_DIR/$name.out" 2>&1 < /dev/null &
}
# sudo goes before setsid: in the new session there is no terminal, and on Ubuntu sudo's cached password is per
# terminal, so "setsid sudo" asks for a password it cannot read and the UPF never starts.
sudo setsid nohup ./bin/upf -c "$CONF/upfcfg.yaml" -l "$RUN_DIR/upf.log" > "$RUN_DIR/upf.out" 2>&1 < /dev/null &
for _ in $(seq 10); do ip link show upfgtp >/dev/null 2>&1 && break; sleep 1; done
ip link show upfgtp >/dev/null 2>&1 || { echo "UPF did not create upfgtp. See $RUN_DIR/upf.out" >&2; exit 1; }

for nf in $NFS; do
  start "$nf" "./bin/$nf" -c "$CONF/${nf}cfg.yaml" -l "$RUN_DIR/$nf.log"
  if [ "$nf" = nrf ]; then
    for _ in $(seq 10); do curl -s -o /dev/null http://127.0.0.10:8000 && break; sleep 1; done
  fi
  sleep 0.5
done
(cd webconsole && start webconsole ./bin/webconsole -c "$CONF/webuicfg.yaml" -l "$RUN_DIR/webconsole.log")

# The iperf3 / ping target on the core side, inside the UE pool so the UE routes to it through the UPF.
sudo ip link add "$SERVER_DEV" type dummy
sudo ip addr add "$SERVER_IP/32" dev "$SERVER_DEV"
sudo ip link set "$SERVER_DEV" up

# Check: every NF still runs, the AMF listens for NGAP, and the SMF has a PFCP association with the UPF.
sleep 3
failed=0
for nf in upf $NFS webconsole; do
  pgrep -x "$nf" >/dev/null || { echo "$nf: NOT running (see $RUN_DIR/$nf.out)" >&2; failed=1; }
done
ss -Hln --sctp | grep -q '127.0.0.18:38412' || { echo "AMF is not listening on 127.0.0.18:38412 (NGAP)" >&2; failed=1; }
assoc() { grep -qs 'Received PFCP Association Setup Accepted' "$RUN_DIR/smf.out" "$RUN_DIR/smf.log"; }
for _ in $(seq 10); do assoc && break; sleep 1; done
assoc ||
  { echo "SMF has no PFCP association with the UPF (see $RUN_DIR/smf.log)" >&2; failed=1; }
[ "$failed" = 0 ] || { echo "Stop with ./scripts/stop_free5gc.sh" >&2; exit 1; }
echo "free5GC running (logs: $RUN_DIR). Server address for measure.sh: $SERVER_IP"
