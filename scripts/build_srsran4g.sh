#!/usr/bin/env bash
# T2: build and install srsRAN 4G with ZeroMQ, at the version pinned in config/versions.env.
# Usage: ./scripts/build_srsran4g.sh   (run scripts/setup.sh first; uses sudo to install)
# Source goes to ~/srsRAN_4G (override with SRSRAN_4G_SRC=/path).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/versions.env"
SRC="${SRSRAN_4G_SRC:-$HOME/srsRAN_4G}"

if [ ! -d "$SRC" ]; then
  git clone --depth 1 --branch "$SRSRAN_4G_TAG" https://github.com/srsran/srsRAN_4G.git "$SRC"
fi
commit="$(git -C "$SRC" rev-parse HEAD)"
if [ "$commit" != "$SRSRAN_4G_COMMIT" ]; then
  echo "Warning: $SRC is at $commit, expected $SRSRAN_4G_COMMIT" >&2
fi

# Our fixes to srsRAN 4G (config/patches/srsran4g_*.patch), applied once. srsran4g_nr_multi_ue.patch makes
# 5G srsUEs pick a random preamble and RRC identity, so several UEs can share a cell (T16).
# srsran4g_nr_extra_drb.patch lets srsUE accept a second, non-default DRB, for an extra QoS flow (T34).
for p in "$REPO_DIR"/config/patches/srsran4g_*.patch; do
  if git -C "$SRC" apply --reverse --check "$p" 2>/dev/null; then
    echo "Already applied: $(basename "$p")"
  else
    git -C "$SRC" apply "$p"
    echo "Applied: $(basename "$p")"
  fi
done

# shellcheck disable=SC2086  # flags are meant to split
cmake -S "$SRC" -B "$SRC/build" $SRSRAN_4G_CMAKE_FLAGS
cmake --build "$SRC/build" -j"$(nproc)"
sudo cmake --install "$SRC/build"
# Fedora installs the libraries to /usr/local/lib64, which its loader does not search by default.
if [ -d /usr/local/lib64 ] && ! grep -qsx /usr/local/lib64 /etc/ld.so.conf /etc/ld.so.conf.d/*.conf; then
  echo /usr/local/lib64 | sudo tee /etc/ld.so.conf.d/usr-local-lib64.conf >/dev/null
fi
sudo ldconfig

# Default configs go to ~/.config/srsran (existing files are kept).
srsran_install_configs.sh user

# The ZMQ plugin must be listed as active, otherwise the virtual radio will not work.
srsenb --version | grep "Active RF plugins:.*zmq"
echo "srsRAN 4G $SRSRAN_4G_TAG installed."
