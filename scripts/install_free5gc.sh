#!/usr/bin/env bash
# T29: install free5GC (a second 5G core, in Go) and its gtp5g kernel module, at the versions in config/versions.env.
# Usage: ./scripts/install_free5gc.sh gtp5g   build, sign and load gtp5g only (the T29 go/no-go check)
#        ./scripts/install_free5gc.sh core    install Go and build the free5GC NFs and webconsole backend
#        ./scripts/install_free5gc.sh         both
# Fedora or Ubuntu; uses sudo. Source goes to ~/gtp5g and ~/free5gc (override with GTP5G_SRC / FREE5GC_SRC).
# MongoDB must already run on 127.0.0.1:27017 (install_open5gs*.sh); free5GC uses its own "free5gc" database.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/versions.env"
. /etc/os-release
GTP5G_SRC="${GTP5G_SRC:-$HOME/gtp5g}"
FREE5GC_SRC="${FREE5GC_SRC:-$HOME/free5gc}"
KVER="$(uname -r)"
# Secure Boot only loads modules signed by an enrolled key. This key pair signs gtp5g; mokutil enrols it.
MOK_DIR=/var/lib/gtp5g-mok

install_gtp5g() {
  case "$ID" in
    fedora) sudo dnf install -y "kernel-devel-$KVER" gcc make elfutils-libelf-devel openssl mokutil ;;
    ubuntu) sudo apt-get install -y "linux-headers-$KVER" build-essential openssl mokutil ;;
    *) echo "Only Fedora and Ubuntu are supported." >&2; exit 1 ;;
  esac

  if [ ! -d "$GTP5G_SRC" ]; then
    git clone --depth 1 --branch "$GTP5G_TAG" https://github.com/free5gc/gtp5g.git "$GTP5G_SRC"
  fi
  # Our fixes (config/patches/gtp5g_*.patch), applied once. gtp5g_kernel_6_19.patch: kernel 6.19 changed the
  # socket connect() signature, which gtp5g only expects from 7.0, so the module does not build on 6.19.
  for p in "$REPO_DIR"/config/patches/gtp5g_*.patch; do
    git -C "$GTP5G_SRC" apply --reverse --check "$p" 2>/dev/null || git -C "$GTP5G_SRC" apply "$p"
  done
  make -C "$GTP5G_SRC" clean >/dev/null
  make -C "$GTP5G_SRC" -j"$(nproc)"

  if mokutil --sb-state 2>/dev/null | grep -q 'SecureBoot enabled'; then
    if ! sudo test -f "$MOK_DIR/MOK.der"; then
      sudo mkdir -p "$MOK_DIR" && sudo chmod 700 "$MOK_DIR"
      sudo openssl req -new -x509 -newkey rsa:2048 -nodes -days 36500 -subj "/CN=gtp5g module signing/" \
        -keyout "$MOK_DIR/MOK.priv" -outform DER -out "$MOK_DIR/MOK.der"
    fi
    sign_file="/usr/src/kernels/$KVER/scripts/sign-file"            # Fedora
    [ -x "$sign_file" ] || sign_file="/usr/src/linux-headers-$KVER/scripts/sign-file"   # Ubuntu
    sudo "$sign_file" sha256 "$MOK_DIR/MOK.priv" "$MOK_DIR/MOK.der" "$GTP5G_SRC/gtp5g.ko"
  fi
  # The steps of gtp5g's "make install", without its modprobe, which fails before the key is enrolled.
  # No modules-load.d entry: start_free5gc.sh loads the module, so it is not loaded at every boot.
  sudo install -m 644 "$GTP5G_SRC/gtp5g.ko" "/lib/modules/$KVER/kernel/drivers/net/gtp5g.ko"
  sudo depmod -a

  if sudo modprobe gtp5g; then
    echo "gtp5g $GTP5G_TAG loaded: $(lsmod | grep -w '^gtp5g')"
    return
  fi
  # Usual cause on a Secure Boot PC: the key is not enrolled yet. Enrolment needs a reboot and a console prompt.
  if mokutil --sb-state 2>/dev/null | grep -q 'SecureBoot enabled' &&
     ! mokutil --test-key "$MOK_DIR/MOK.der" 2>&1 | grep -q 'is already enrolled'; then
    echo "Enrolling the signing key. Choose a one-time password now; after the reboot, the blue MOK Manager"
    echo "screen asks for it: Enroll MOK -> Continue -> Yes -> password -> Reboot."
    sudo mokutil --import "$MOK_DIR/MOK.der"
    echo "Now reboot, then run this again: ./scripts/install_free5gc.sh gtp5g" >&2
    exit 2
  fi
  echo "gtp5g did not load. See: sudo dmesg | tail" >&2
  exit 1
}

install_core() {
  # Go from the official tarball; distro packages lag behind what free5GC's go.mod asks for.
  if [ "$(/usr/local/go/bin/go env GOVERSION 2>/dev/null)" != "go$GO_VERSION" ]; then
    local arch; arch="$(uname -m)"; arch="${arch/x86_64/amd64}"; arch="${arch/aarch64/arm64}"
    curl -fsSL "https://go.dev/dl/go$GO_VERSION.linux-$arch.tar.gz" -o "/tmp/go$GO_VERSION.tar.gz"
    sudo rm -rf /usr/local/go
    sudo tar -C /usr/local -xzf "/tmp/go$GO_VERSION.tar.gz"
    rm -f "/tmp/go$GO_VERSION.tar.gz"
  fi
  export PATH="/usr/local/go/bin:$PATH"

  if [ ! -d "$FREE5GC_SRC" ]; then
    git clone --depth 1 --recurse-submodules --shallow-submodules --branch "$FREE5GC_TAG" \
      https://github.com/free5gc/free5gc.git "$FREE5GC_SRC"
  fi
  # free5gc_upf_gtp5g_0_10_3.patch: go-upf v4.3.0 refuses gtp5g 0.10.3 (it accepts < 0.10.3), but 0.10.2 does not
  # build on kernel 6.18+. 0.10.3 keeps the same netlink interface, so the patch widens the range to < 0.10.4.
  p="$REPO_DIR/config/patches/free5gc_upf_gtp5g_0_10_3.patch"
  git -C "$FREE5GC_SRC/NFs/upf" apply --reverse --check "$p" 2>/dev/null || git -C "$FREE5GC_SRC/NFs/upf" apply "$p"
  # All NFs, and the webconsole backend only: its REST API adds subscribers (configure_free5gc.sh).
  # The frontend needs Node and yarn and is not used here.
  make -C "$FREE5GC_SRC" nfs webconsole/bin/webconsole

  missing=0
  for nf in nrf amf smf upf ausf udm udr pcf nssf; do
    [ -x "$FREE5GC_SRC/bin/$nf" ] || { echo "Missing $FREE5GC_SRC/bin/$nf" >&2; missing=1; }
  done
  [ -x "$FREE5GC_SRC/webconsole/bin/webconsole" ] || { echo "Missing webconsole backend" >&2; missing=1; }
  [ "$missing" = 0 ] || exit 1
  echo "free5GC $FREE5GC_TAG built in $FREE5GC_SRC/bin (Go $GO_VERSION)."
}

case "${1:-all}" in
  gtp5g) install_gtp5g ;;
  core) install_core ;;
  all) install_gtp5g; install_core ;;
  *) echo "Usage: $0 [gtp5g|core|all]" >&2; exit 1 ;;
esac
