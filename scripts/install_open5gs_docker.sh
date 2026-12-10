#!/usr/bin/env bash
# T4 (Docker): run MongoDB and the Open5GS 5G core in containers, for hosts where install_open5gs.sh
# cannot work because there is no Open5GS or MongoDB package (Ubuntu 26.04).
# Usage: ./scripts/install_open5gs_docker.sh   (needs Docker with the compose plugin; then configure_open5gs_docker.sh)
# Stop the core: docker compose -f docker/compose.yaml down   (MongoDB data is kept in a volume)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/versions.env"
COMPOSE=(docker compose -f "$REPO_DIR/docker/compose.yaml")

command -v docker >/dev/null || { echo "Docker is not installed." >&2; exit 1; }
# A native Open5GS would hold the same addresses and ports.
if systemctl is-active --quiet open5gs-amfd 2>/dev/null; then
  echo "Open5GS already runs natively (open5gs-amfd). Use one or the other." >&2
  exit 1
fi

# Build the image (Ubuntu 24.04 + ppa:open5gs/latest) and start every network function.
"${COMPOSE[@]}" build
"${COMPOSE[@]}" up -d

installed="$(docker run --rm --entrypoint dpkg-query cm-srsran/open5gs:latest -W -f='${Version}' open5gs-amf)"
case "$installed" in
  "$OPEN5GS_VERSION"*) ;;
  *) echo "Warning: Open5GS $installed in the image, expected $OPEN5GS_VERSION (config/versions.env)" >&2 ;;
esac

# Check: MongoDB answers, and the 5G and 4G core functions are running.
for _ in $(seq 15); do
  docker exec open5gs-mongodb mongosh --quiet --eval 'db.runCommand({ ping: 1 }).ok' 2>/dev/null | grep -qx 1 && break
  sleep 1
done
docker exec open5gs-mongodb mongosh --quiet --eval 'db.runCommand({ ping: 1 }).ok' | grep -qx 1 ||
  { echo "MongoDB is not answering" >&2; exit 1; }
sleep 3
failed=0
for nf in nrf scp amf smf upf ausf udm udr pcf nssf bsf mme sgwc sgwu hss pcrf; do
  if [ "$(docker inspect -f '{{.State.Running}}' "open5gs-$nf" 2>/dev/null)" = true ]; then echo "open5gs-$nf: running"
  else echo "open5gs-$nf: NOT running" >&2; failed=1; fi
done
[ "$failed" = 0 ] || { echo "See: docker logs open5gs-<name>, /var/log/open5gs/<name>.log" >&2; exit 1; }
echo "MongoDB $(docker exec open5gs-mongodb mongod --version | sed -n 's/^db version v//p') and Open5GS $installed running in Docker."
