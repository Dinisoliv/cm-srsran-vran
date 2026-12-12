#!/usr/bin/env bash
# T22: CU/DU split. The same 5G cell run two ways, one after the other, with the same measurement:
#   gnb    one program (gnb, gnb.yaml), as in every other test
#   split  srscu (cu.yaml: RRC, PDCP, NGAP/GTP-U to the core) + srsdu (du.yaml: RLC, MAC, PHY, ZMQ radio),
#          connected over F1 on the loopback: F1-C (F1AP over SCTP) and F1-U (GTP-U)
# The F1AP capture from the split run shows the DU's F1 Setup and the UE's attach messages crossing F1.
# Usage: ./scripts/cu_du_split.sh   (Open5GS running, nothing else; TESTS, DURATION, REPS as in measure.sh)
# Output: results/cu_du_split/<timestamp>/  gnb/ and split/ (measure.sh output), f1ap.pcap, f1ap.txt, summary.csv
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO_DIR/results/cu_du_split/$(date +%Y%m%d-%H%M%S)"
export TESTS="${TESTS:-ping tcp}"
trap '"$REPO_DIR/scripts/stop_5g.sh" >/dev/null || true' EXIT

for mode in gnb split; do
  echo "=== $mode"
  SPLIT=$([ "$mode" = split ] && echo 1 || echo 0) "$REPO_DIR/scripts/start_5g.sh"
  OUT="$OUT/$mode" "$REPO_DIR/scripts/measure.sh" "5g_$mode"
  "$REPO_DIR/scripts/stop_5g.sh"
done

# srsRAN writes F1AP with link type 154 (user DLT 7); tell tshark it is F1AP.
cp /tmp/cu_f1ap.pcap "$OUT/f1ap.pcap"
F1AP=(-o 'uat:user_dlts:"User 7 (DLT=154)","f1ap","0","","0",""')
{
  echo "# F1AP between srsdu and srscu (tshark summary), then the DU's F1 Setup Request in full"
  tshark -r "$OUT/f1ap.pcap" "${F1AP[@]}" 2>/dev/null
  echo
  tshark -r "$OUT/f1ap.pcap" "${F1AP[@]}" -Y 'f1ap.procedureCode == 1 && f1ap.F1SetupRequest_element' -V 2>/dev/null |
    sed -n '/F1 Application Protocol/,$p'
} > "$OUT/f1ap.txt"

# Means over the reps, gnb vs. split.
python3 - "$OUT" <<'EOF' | tee "$OUT/summary.csv" | column -s, -t
import csv, statistics, sys
from collections import defaultdict
vals = {}
for mode in ("gnb", "split"):
    v = defaultdict(list)
    for r in csv.DictReader(open(f"{sys.argv[1]}/{mode}/summary.csv")):
        try: v[(r["test"], r["metric"])].append(float(r["value"]))
        except ValueError: pass
    # The base station's CPU: gnb alone, or srscu + srsdu (per run, then averaged)
    for t in {t for t, m in v}:
        if mode == "gnb":
            v[(t, "cpu_ran_pct")] = v.get((t, "cpu_gnb_pct"), [])
        else:
            v[(t, "cpu_ran_pct")] = [c + d for c, d in zip(v.get((t, "cpu_srscu_pct"), []), v.get((t, "cpu_srsdu_pct"), []))]
    vals[mode] = v
print("test,metric,gnb,split")
for k in vals["gnb"]:
    if vals["split"].get(k) and vals["gnb"][k]:
        print(f"{k[0]},{k[1]},{statistics.mean(vals['gnb'][k]):.2f},{statistics.mean(vals['split'][k]):.2f}")
EOF
echo "Results: $OUT"
