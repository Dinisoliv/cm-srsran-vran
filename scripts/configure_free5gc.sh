#!/usr/bin/env bash
# T29: add our SIMs (config/5g/subscriber.env: IMSI and EXTRA_IMSIS) to free5GC, through the webconsole REST API.
# Usage: ./scripts/configure_free5gc.sh   (free5GC must be running: ./scripts/start_free5gc.sh)
# Writes to MongoDB's "free5gc" database only; the Open5GS subscribers stay untouched. Re-running replaces them.
# Slice 2 (SLICE2_IMSI, T26) is left out: config/free5gc/ only has slice SST 1.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/5g/subscriber.env"
API="${FREE5GC_WEBUI:-http://127.0.0.1:5000}/api"
PLMN=00101
SNSSAI_HEX=01    # SST 1 with no SD, as free5GC writes it in keys (openapi SnssaiModelsToHex)

# Default account the webconsole creates on first start.
token="$(curl -fsS -X POST "$API/login" -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"free5gc"}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')" ||
  { echo "Cannot log in to the webconsole at $API. Is free5GC running (start_free5gc.sh)?" >&2; exit 1; }

subscriber() {    # imsi: the subscription as the webconsole's "Add a subscription" example, with our values
  cat <<EOF
{
  "plmnID": "$PLMN",
  "ueId": "imsi-$1",
  "AuthenticationSubscription": {
    "authenticationManagementField": "8000",
    "authenticationMethod": "5G_AKA",
    "milenage": {"op": {"encryptionAlgorithm": 0, "encryptionKey": 0, "opValue": ""}},
    "opc": {"encryptionAlgorithm": 0, "encryptionKey": 0, "opcValue": "$OPC"},
    "permanentKey": {"encryptionAlgorithm": 0, "encryptionKey": 0, "permanentKeyValue": "$K"},
    "sequenceNumber": "000000000020"
  },
  "AccessAndMobilitySubscriptionData": {
    "gpsis": ["msisdn-"],
    "nssai": {"defaultSingleNssais": [{"sst": $SST, "isDefault": true}], "singleNssais": []},
    "subscribedUeAmbr": {"downlink": "1 Gbps", "uplink": "1 Gbps"}
  },
  "SessionManagementSubscriptionData": [{
    "singleNssai": {"sst": $SST},
    "dnnConfigurations": {
      "$APN": {
        "sscModes": {"defaultSscMode": "SSC_MODE_1", "allowedSscModes": ["SSC_MODE_2", "SSC_MODE_3"]},
        "pduSessionTypes": {"defaultSessionType": "IPV4", "allowedSessionTypes": ["IPV4"]},
        "sessionAmbr": {"uplink": "1 Gbps", "downlink": "1 Gbps"},
        "5gQosProfile": {"5qi": 9, "arp": {"priorityLevel": 8}, "priorityLevel": 8}
      }
    }
  }],
  "SmfSelectionSubscriptionData": {"subscribedSnssaiInfos": {"$SNSSAI_HEX": {"dnnInfos": [{"dnn": "$APN"}]}}},
  "AmPolicyData": {"subscCats": ["free5gc"]},
  "SmPolicyData": {"smPolicySnssaiData": {"$SNSSAI_HEX": {"snssai": {"sst": $SST}, "smPolicyDnnData": {"$APN": {"dnn": "$APN"}}}}},
  "FlowRules": [],
  "QosFlows": []
}
EOF
}

for imsi in $IMSI ${EXTRA_IMSIS:-}; do
  curl -fsS -o /dev/null -X DELETE "$API/subscriber/imsi-$imsi/$PLMN" -H "Token: $token" 2>/dev/null || true
  subscriber "$imsi" | curl -fsS -o /dev/null -X POST "$API/subscriber/imsi-$imsi/$PLMN" \
    -H "Token: $token" -H 'Content-Type: application/json' --data-binary @- ||
    { echo "Adding $imsi failed (see /tmp/free5gc/webconsole.log)" >&2; exit 1; }
  echo "Subscriber $imsi added (slice SST $SST, DNN $APN)."
done
