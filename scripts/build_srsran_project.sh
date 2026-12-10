#!/usr/bin/env bash
# T3: build and install the srsRAN Project gNB with ZeroMQ, at the version pinned in config/versions.env.
# Usage: ./scripts/build_srsran_project.sh   (run scripts/setup.sh first; uses sudo to install)
# Source goes to ~/srsRAN_Project (override with SRSRAN_PROJECT_SRC=/path).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/versions.env"
SRC="${SRSRAN_PROJECT_SRC:-$HOME/srsRAN_Project}"

if [ ! -d "$SRC" ]; then
  git clone --depth 1 --branch "$SRSRAN_PROJECT_TAG" https://github.com/srsran/srsRAN_Project.git "$SRC"
fi
commit="$(git -C "$SRC" rev-parse HEAD)"
if [ "$commit" != "$SRSRAN_PROJECT_COMMIT" ]; then
  echo "Warning: $SRC is at $commit, expected $SRSRAN_PROJECT_COMMIT" >&2
fi

# shellcheck disable=SC2086  # flags are meant to split
cmake -S "$SRC" -B "$SRC/build" $SRSRAN_PROJECT_CMAKE_FLAGS

# Without libzmq, cmake silently builds a gNB with no ZMQ radio. Stop here instead of after a long build.
if ! grep -qE '^ZEROMQ_FOUND:INTERNAL=(1|TRUE|ON)$' "$SRC/build/CMakeCache.txt"; then
  echo "ZeroMQ not found by cmake. Install libzmq3-dev (scripts/setup.sh) and delete $SRC/build." >&2
  exit 1
fi

cmake --build "$SRC/build" -j"$(nproc)"
sudo cmake --install "$SRC/build"
# Fedora installs the libraries to /usr/local/lib64, which its loader does not search by default.
if [ -d /usr/local/lib64 ] && ! grep -qsx /usr/local/lib64 /etc/ld.so.conf /etc/ld.so.conf.d/*.conf; then
  echo /usr/local/lib64 | sudo tee /etc/ld.so.conf.d/usr-local-lib64.conf >/dev/null
fi
sudo ldconfig

command -v gnb >/dev/null || { echo "gnb not on PATH after install" >&2; exit 1; }
echo "srsRAN Project $SRSRAN_PROJECT_TAG installed: $(command -v gnb)"
