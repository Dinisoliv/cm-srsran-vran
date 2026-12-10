#!/usr/bin/env bash
# T17: set the noise of the running noise channel (start_5g_noise.sh), over XML-RPC.
# Usage: ./scripts/noise.sh dl|ul <dB>   noise power in dB relative to full scale; -999 = off
#        ./scripts/noise.sh               show the last measured power and SNR per direction
# The channel prints the signal power, noise power and SNR once per second to /tmp/srsran-5g/noise.out.
set -euo pipefail

RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"
if [ $# -eq 0 ]; then
  grep -E '^(DL|UL):' "$RUN_DIR/noise.out" | tail -2
  exit 0
fi
case "${1:-}" in
  dl|ul) ;;
  *) echo "usage: $0 dl|ul <dB>   (or no arguments to show the current SNR)" >&2; exit 1 ;;
esac
python3 -c 'import sys, xmlrpc.client as x
getattr(x.ServerProxy("http://localhost:8098"), "set_%s_noise_db" % sys.argv[1])(float(sys.argv[2]))' "$1" "${2:?noise in dB}"
echo "$1 noise set to $2 dB"
