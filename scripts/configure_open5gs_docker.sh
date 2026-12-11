#!/usr/bin/env bash
# T8 (Docker): add the UE's SIM to the containerized Open5GS, as configure_open5gs.sh does natively.
# Usage: ./scripts/configure_open5gs_docker.sh   (after install_open5gs_docker.sh; safe to re-run)
# - config/5g/{amf,nrf}.yaml and config/4g/mme.yaml are mounted into the containers (docker/compose.yaml); restarting applies edits
# - adds or updates the subscribers in config/5g/subscriber.env (IMSI and EXTRA_IMSIS)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/5g"
COMPOSE=(docker compose -f "$REPO_DIR/docker/compose.yaml")
. "$CONF/subscriber.env"

# NRF first: the other functions register with it when they start.
"${COMPOSE[@]}" restart nrf
sleep 1
"${COMPOSE[@]}" restart scp amf smf upf ausf udm udr pcf nssf bsf hss pcrf sgwu sgwc mme

# Subscriber document as written by Open5GS's open5gs-dbctl 2.8.0 ("add"), upserted by IMSI.
# Keep in step with configure_open5gs.sh.
ALL_IMSIS="$IMSI ${EXTRA_IMSIS:-} $SLICE2_IMSI"
for IMSI in $ALL_IMSIS; do
  docker exec open5gs-mongodb mongosh --quiet mongodb://localhost/open5gs --eval "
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

# Check: the 5G functions run again and the AMF loaded our PLMN.
sleep 3
failed=0
for nf in nrf scp amf smf upf ausf udm udr pcf nssf bsf mme sgwc sgwu hss pcrf; do
  [ "$(docker inspect -f '{{.State.Running}}' "open5gs-$nf" 2>/dev/null)" = true ] ||
    { echo "open5gs-$nf: NOT running" >&2; failed=1; }
done
[ "$failed" = 0 ] || { echo "See: docker logs open5gs-<name>, /var/log/open5gs/<name>.log" >&2; exit 1; }
docker exec open5gs-amf grep -q 'mcc: 001' /etc/open5gs/amf.yaml
docker exec open5gs-mme grep -q 'mcc: 001' /etc/open5gs/mme.yaml
echo "Open5GS (Docker) configured: PLMN 001/01, TAC 7 (5G and 4G), subscribers $(echo $ALL_IMSIS) (APN $APN). UE IPs come from 10.45.0.0/16."
