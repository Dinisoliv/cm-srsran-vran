#!/usr/bin/env bash
# T4: install MongoDB and the Open5GS 5G core, and start them as system services.
# Usage: ./scripts/install_open5gs.sh   (Ubuntu only; uses sudo)
# Configuration for our network (PLMN, subscriber, addresses) is T8, in config/5g/.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/versions.env"
. /etc/os-release
if [ "$ID" != ubuntu ]; then
  echo "Only Ubuntu is supported (Open5GS PPA). On other distros build Open5GS from source." >&2
  exit 1
fi

# MongoDB: Open5GS keeps its subscriber database here.
if ! command -v mongod >/dev/null; then
  sudo apt-get install -y gnupg curl
  curl -fsSL "https://www.mongodb.org/static/pgp/server-${MONGODB_SERIES}.asc" |
    sudo gpg --dearmor --yes -o "/usr/share/keyrings/mongodb-server-${MONGODB_SERIES}.gpg"
  echo "deb [ arch=amd64,arm64 signed-by=/usr/share/keyrings/mongodb-server-${MONGODB_SERIES}.gpg ] https://repo.mongodb.org/apt/ubuntu ${VERSION_CODENAME}/mongodb-org/${MONGODB_SERIES} multiverse" |
    sudo tee "/etc/apt/sources.list.d/mongodb-org-${MONGODB_SERIES}.list" >/dev/null
  sudo apt-get update
  sudo apt-get install -y mongodb-org
fi
sudo systemctl enable --now mongod

# Open5GS: one systemd service per network function (AMF, SMF, UPF, ...).
if ! dpkg -s open5gs >/dev/null 2>&1; then
  sudo apt-get install -y software-properties-common
  sudo add-apt-repository -y ppa:open5gs/latest
  sudo apt-get update
  sudo apt-get install -y open5gs
fi

installed="$(dpkg-query -W -f='${Version}' open5gs)"
case "$installed" in
  "$OPEN5GS_VERSION"*) ;;
  *) echo "Warning: Open5GS $installed installed, expected $OPEN5GS_VERSION (config/versions.env)" >&2 ;;
esac

# Check: MongoDB answers, and the 5G core functions are running.
sleep 3
mongosh --quiet --eval 'db.runCommand({ ping: 1 }).ok' | grep -qx 1 || { echo "MongoDB is not answering" >&2; exit 1; }
failed=0
for nf in nrfd scpd amfd smfd upfd ausfd udmd udrd pcfd nssfd bsfd; do
  if systemctl is-active --quiet "open5gs-$nf"; then echo "open5gs-$nf: running"
  else echo "open5gs-$nf: NOT running" >&2; failed=1; fi
done
[ "$failed" = 0 ] || { echo "See: journalctl -u open5gs-<name> -n 30" >&2; exit 1; }
echo "MongoDB $(mongod --version | sed -n 's/^db version v//p') and Open5GS $installed installed and running."
