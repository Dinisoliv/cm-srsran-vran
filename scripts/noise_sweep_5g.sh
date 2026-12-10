#!/usr/bin/env bash
# T17: noise sweep on 5G. For each direction, start 5G through the noise channel (start_5g_noise.sh), run a
# TCP transfer in that direction, and step the noise up. At each level: wait SETTLE s for link adaptation,
# then average the gNB's metrics (one row per 1000 slots) over WINDOW s. Stops a direction early if the UE
# disconnects or srsUE crashes. ~4 min per direction.
# Usage: ./scripts/noise_sweep_5g.sh [dl] [ul]   (default: both)
#        DL_LEVELS="-999 -30 -20" UL_LEVELS="..." SETTLE=5 WINDOW=10 ./scripts/noise_sweep_5g.sh dl
# Output: results/t17_noise/<timestamp>/<dir>/ (gnb.out, ue.out, noise.out, marks.txt) and summary.csv
#
# Use the gNB's numbers, not iperf3's: with noise the decoders need more iterations, the ZMQ link runs
# slower than real time, and wall-clock rates drop with it. The gNB counts per radio slot.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO_DIR/scripts"
RUN_DIR=/tmp/srsran-5g
OUT="${OUT:-$REPO_DIR/results/t17_noise/$(date +%Y%m%d-%H%M%S)}"
DL_LEVELS="${DL_LEVELS:--999 -35 -30 -27 -24 -21 -18 -15 -12}"
UL_LEVELS="${UL_LEVELS:--999 -25 -20 -15 -12 -9 -6 -3 0}"
SETTLE="${SETTLE:-5}"
WINDOW="${WINDOW:-15}"
# srsUE always reports CQI 15, so the gNB can lower the downlink MCS only through OLLA (HARQ feedback), which
# by default may take at most 4 CQI steps off (MCS ~20). 15 lets it go down to MCS 0 (docs/t17_channel_noise.md).
GNB_ARGS="${GNB_ARGS-cell_cfg pdsch --olla_max_cqi_offset 15}"
SERVER_IP=10.45.0.1
[ $# -eq 0 ] && set -- dl ul

sudo -v || exit 1
while true; do sudo -n true; sleep 50; done 2>/dev/null &
KEEPALIVE=$!
cleanup() { kill "$KEEPALIVE" 2>/dev/null; sudo pkill -x iperf3 2>/dev/null; "$S/stop_5g.sh" >/dev/null 2>&1; }
trap cleanup EXIT

metric_rows() { grep -cE '^ *[0-9]+ +[0-9a-f]+ +\|' "$RUN_DIR/gnb.out"; }
noise_rows() { grep -cE '^(DL|UL):' "$RUN_DIR/noise.out"; }

for dir in "$@"; do
  case "$dir" in
    dl) levels=$DL_LEVELS; iperf_dir=(-R) ;;
    ul) levels=$UL_LEVELS; iperf_dir=() ;;
    *) echo "unknown direction: $dir (use dl or ul)" >&2; exit 1 ;;
  esac
  d="$OUT/$dir"; mkdir -p "$d"
  echo "=== $dir: levels $levels"
  if ! GNB_ARGS="$GNB_ARGS" "$S/start_5g_noise.sh"; then
    echo "5G did not start; skipping $dir" >&2; "$S/stop_5g.sh" >/dev/null 2>&1; continue
  fi
  n_levels=$(wc -w <<< "$levels")
  sudo iperf3 -s -B "$SERVER_IP" -1 -D
  sleep 1
  sudo ip netns exec ue1 iperf3 -c "$SERVER_IP" "${iperf_dir[@]}" -t $((n_levels * (SETTLE + WINDOW) + 10)) \
    > "$d/iperf.txt" 2>&1 &
  sleep 3
  : > "$d/marks.txt"
  for n in $levels; do
    if ! pgrep -x srsue >/dev/null; then echo "  srsUE is gone (crashed?); stopping $dir" >&2; break; fi
    if grep -q "RRC Release" "$RUN_DIR/ue.out"; then echo "  the UE was released; stopping $dir" >&2; break; fi
    "$S/noise.sh" "$dir" "$n" >/dev/null || { echo "  cannot reach the noise channel" >&2; break; }
    sleep "$SETTLE"
    g0=$(metric_rows); n0=$(noise_rows)
    sleep "$WINDOW"
    echo "$n $g0 $(metric_rows) $n0 $(noise_rows)" >> "$d/marks.txt"
    echo "  noise $n dB: $(grep -E '^ *[0-9]+ +[0-9a-f]+ +\|' "$RUN_DIR/gnb.out" | tail -1)"
  done
  sudo pkill -x iperf3 2>/dev/null
  "$S/stop_5g.sh" >/dev/null
  cp "$RUN_DIR/gnb.out" "$RUN_DIR/ue.out" "$RUN_DIR/noise.out" "$d/"
  sleep 2
done

python3 - "$OUT" <<'EOF'
import csv, math, os, re, sys

out = sys.argv[1]
ROW = re.compile(r'^ *\d+ +[0-9a-f]+ +\|')

def num(s):  # '29M' -> 29e6, '767k' -> 767e3, 'n/a' / 'ovl' -> None
    m = re.fullmatch(r'(-?[\d.]+)([kMG]?)', s)
    return float(m.group(1)) * {'': 1, 'k': 1e3, 'M': 1e6, 'G': 1e9}[m.group(2)] if m else None

def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None

def fmt(x, nd=1):
    return '' if x is None else f'{x:.{nd}f}'

rows_out = []
for dirn in ('dl', 'ul'):
    d = os.path.join(out, dirn)
    if not os.path.exists(os.path.join(d, 'marks.txt')):
        continue
    gnb = [l for l in open(os.path.join(d, 'gnb.out')) if ROW.match(l)]
    noise = [l for l in open(os.path.join(d, 'noise.out')) if re.match(r'^(DL|UL):', l)]
    ue = open(os.path.join(d, 'ue.out')).read()
    marks = [l.split() for l in open(os.path.join(d, 'marks.txt')) if l.strip()]
    for i, (level, g0, g1, n0, n1) in enumerate(marks):
        rows = [l.split('|') for l in gnb[int(g0):int(g1)]]
        dl = [r[1].split() for r in rows]
        ul = [r[2].split() for r in rows]
        meas = [l for l in noise[int(n0):int(n1)] if l.startswith(dirn.upper() + ':')]
        snr = [float(m.group(1)) for l in meas if (m := re.search(r'SNR +(-?[\d.]+) dB', l))]
        msps = [float(m.group(1)) for l in meas if (m := re.search(r'\( *([\d.]+) Msps', l))]
        def bler(cols, ok_i, nok_i):
            ok = sum(num(c[ok_i]) or 0 for c in cols); nok = sum(num(c[nok_i]) or 0 for c in cols)
            return 100 * nok / (ok + nok) if ok + nok else None
        state = 'ok' if rows else 'stalled (no gNB metrics in the window)'
        rows_out.append({
            'dir': dirn, 'noise_db': level, 'snr_db': fmt(mean(snr)), 'link_msps': fmt(mean(msps), 2),
            'gnb_rows': len(rows),
            'dl_cqi': fmt(mean(num(c[0]) for c in dl)), 'dl_mcs': fmt(mean(num(c[2]) for c in dl)),
            'dl_mac_mbps': fmt(mean((num(c[3]) or 0) / 1e6 for c in dl)), 'dl_bler_pct': fmt(bler(dl, 4, 5)),
            'ul_sinr_db': fmt(mean(num(c[0]) for c in ul)), 'ul_mcs': fmt(mean(num(c[3]) for c in ul)),
            'ul_mac_mbps': fmt(mean((num(c[4]) or 0) / 1e6 for c in ul)), 'ul_bler_pct': fmt(bler(ul, 5, 6)),
            'state': state,
        })
    if 'crashed' in ue and rows_out and rows_out[-1]['dir'] == dirn:
        rows_out[-1]['state'] = 'srsue crashed after this level'
    elif 'RRC Release' in ue and rows_out and rows_out[-1]['dir'] == dirn:
        rows_out[-1]['state'] = 'ue released after this level'

if rows_out:
    with open(os.path.join(out, 'summary.csv'), 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(rows_out[0]), lineterminator='\n')
        w.writeheader(); w.writerows(rows_out)
    for r in rows_out:
        print(' '.join(f'{k}={v}' for k, v in r.items()))
    print('Summary:', os.path.join(out, 'summary.csv'))
EOF
