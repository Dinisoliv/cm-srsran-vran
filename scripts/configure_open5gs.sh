#!/usr/bin/env bash
# T8: set Open5GS to our test network and add the UE's SIM to its database.
# Usage: ./scripts/configure_open5gs.sh   (after install_open5gs.sh; uses sudo; safe to re-run)
# - config/5g/{amf,nrf,nssf,smf,upf}.yaml and config/4g/mme.yaml -> /etc/open5gs (originals kept once as *.yaml.orig)
# - creates ogstun2 (10.46.0.1/16) for slice 2's DNN, the way the open5gs package creates ogstun (T26)
# - runs Open5GS's own 4G core too (MME, SGW, HSS, PCRF), for CORE=open5gs ./scripts/start_4g.sh;
#   the default 4G setup still uses srsEPC (config/4g)
# - adds or updates the subscribers in config/5g/subscriber.env (IMSI and EXTRA_IMSIS)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/5g"
. "$CONF/subscriber.env"

for src in "$CONF"/{amf,nrf,nssf,smf,upf}.yaml "$REPO_DIR/config/4g/mme.yaml"; do
  f="$(basename "$src" .yaml)"
  [ -e "/etc/open5gs/$f.yaml.orig" ] || sudo cp "/etc/open5gs/$f.yaml" "/etc/open5gs/$f.yaml.orig"
  sudo install -m 644 "$src" "/etc/open5gs/$f.yaml"
done

# Slice 2's DNN (T26) leaves the UPF through ogstun2. systemd-networkd keeps it across reboots, like the
# package's /etc/systemd/network/99-open5gs.{netdev,network} do for ogstun.
printf '[NetDev]\nName=ogstun2\nKind=tun\n' | sudo tee /etc/systemd/network/99-open5gs-ogstun2.netdev >/dev/null
printf '[Match]\nName=ogstun2\n\n[Network]\nAddress=10.46.0.1/16\n\n[Link]\nMTUBytes=1400\nRequiredForOnline=false\n' |
  sudo tee /etc/systemd/network/99-open5gs-ogstun2.network >/dev/null
sudo networkctl reload
for _ in $(seq 10); do ip -4 addr show ogstun2 2>/dev/null | grep -q 10.46.0.1 && break; sleep 1; done

# NRF first: the other functions register with it when they start.
sudo systemctl restart open5gs-nrfd
sleep 1
sudo systemctl restart open5gs-scpd open5gs-amfd open5gs-smfd open5gs-upfd open5gs-ausfd \
  open5gs-udmd open5gs-udrd open5gs-pcfd open5gs-nssfd open5gs-bsfd

# 4G (EPC) functions, for CORE=open5gs. Earlier versions of this script disabled them, so enable them again.
# SMF and UPF (above) act as the PGW.
sudo systemctl unmask open5gs-mmed open5gs-sgwcd open5gs-sgwud open5gs-hssd open5gs-pcrfd
sudo systemctl enable open5gs-mmed open5gs-sgwcd open5gs-sgwud open5gs-hssd open5gs-pcrfd
sudo systemctl restart open5gs-hssd open5gs-pcrfd open5gs-sgwud open5gs-sgwcd open5gs-mmed

# Subscriber document as written by Open5GS's open5gs-dbctl 2.8.0 ("add"), upserted by IMSI.
ALL_IMSIS="$IMSI ${EXTRA_IMSIS:-} $SLICE2_IMSI"
for IMSI in $ALL_IMSIS; do
  mongosh --quiet mongodb://localhost/open5gs --eval "
  const slice1 = { sst: NumberInt($SST), default_indicator: true, _id: new ObjectId(), session: [{
      name: '$APN', type: NumberInt(3), _id: new ObjectId(), pcc_rule: [],
      qos: { index: NumberInt(9), arp: { priority_level: NumberInt(8), pre_emption_capability: NumberInt(1), pre_emption_vulnerability: NumberInt(2) } },
      ambr: { downlink: { value: NumberInt(1000000000), unit: NumberInt(0) }, uplink: { value: NumberInt(1000000000), unit: NumberInt(0) } } }] };
  // T26: the slice-2 SIM has only slice 2, with a smaller AMBR and another 5QI.
  const slice2 = { sst: NumberInt($SLICE2_SST), sd: '$SLICE2_SD', default_indicator: true, _id: new ObjectId(), session: [{
      name: '$SLICE2_APN', type: NumberInt(3), _id: new ObjectId(), pcc_rule: [],
      qos: { index: NumberInt($SLICE2_5QI), arp: { priority_level: NumberInt(8), pre_emption_capability: NumberInt(1), pre_emption_vulnerability: NumberInt(2) } },
      ambr: { downlink: { value: NumberInt($((SLICE2_AMBR_MBPS * 1000000))), unit: NumberInt(0) }, uplink: { value: NumberInt($((SLICE2_AMBR_MBPS * 1000000))), unit: NumberInt(0) } } }] };
  const doc = {
    schema_version: NumberInt(1), imsi: '$IMSI', msisdn: [], imeisv: [], mme_host: [], mm_realm: [], purge_flag: [],
    slice: ['$IMSI' === '$SLICE2_IMSI' ? slice2 : slice1],
    security: { k: '$K', op: null, opc: '$OPC', amf: '8000' },
    ambr: { downlink: { value: NumberInt(1000000000), unit: NumberInt(0) }, uplink: { value: NumberInt(1000000000), unit: NumberInt(0) } },
    access_restriction_data: 32, network_access_mode: 0, subscriber_status: 0, operator_determined_barring: 0,
    subscribed_rau_tau_timer: 12, __v: 0 };
  db.subscribers.replaceOne({ imsi: '$IMSI' }, doc, { upsert: true });
  print('subscriber ' + db.subscribers.findOne({ imsi: '$IMSI' }).imsi + ': in database');
  "
done

# Check: the 5G and 4G functions run again and the AMF and MME loaded our PLMN.
sleep 3
failed=0
for nf in nrfd scpd amfd smfd upfd ausfd udmd udrd pcfd nssfd bsfd mmed sgwcd sgwud hssd pcrfd; do
  systemctl is-active --quiet "open5gs-$nf" || { echo "open5gs-$nf: NOT running" >&2; failed=1; }
done
[ "$failed" = 0 ] || { echo "See: journalctl -u open5gs-<name> -n 30" >&2; exit 1; }
sudo grep -q 'mcc: 001' /etc/open5gs/amf.yaml
sudo grep -q 'mcc: 001' /etc/open5gs/mme.yaml
ip -4 addr show ogstun2 | grep -q 10.46.0.1 || { echo "ogstun2 has no 10.46.0.1; see networkctl status ogstun2" >&2; exit 1; }
echo "Open5GS configured: PLMN 001/01, TAC 7 (5G and 4G), subscribers $(echo $ALL_IMSIS) (APN $APN). UE IPs come from 10.45.0.0/16."
echo "Slice 2 (T26): SST $SLICE2_SST SD $SLICE2_SD, DNN $SLICE2_APN, UE IPs from 10.46.0.0/16 on ogstun2."
