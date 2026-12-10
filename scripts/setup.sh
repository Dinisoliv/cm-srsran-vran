#!/usr/bin/env bash
# T1: install build and analysis dependencies for srsRAN 4G, srsRAN Project and the experiments.
# Usage: ./scripts/setup.sh   (runs sudo for the package manager)
set -euo pipefail

. /etc/os-release
echo "Detected: ${PRETTY_NAME}"

case "${ID} ${ID_LIKE:-}" in
  *ubuntu*|*debian*)
    sudo apt-get update
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
      build-essential cmake make gcc g++ pkg-config git \
      libfftw3-dev libmbedtls-dev libboost-program-options-dev libconfig++-dev \
      libsctp-dev libzmq3-dev libyaml-cpp-dev libgtest-dev \
      iproute2 iputils-ping net-tools iperf3 tcpdump tshark tmux \
      python3 python3-pandas python3-matplotlib gnuradio ffmpeg
    ;;
  *fedora*|*rhel*)
    # Untested.
    sudo dnf install -y \
      gcc gcc-c++ make cmake pkgconf-pkg-config git \
      fftw-devel mbedtls-devel boost-devel libconfig-devel \
      lksctp-tools-devel zeromq-devel yaml-cpp-devel gtest-devel \
      iproute iputils net-tools iperf3 tcpdump wireshark-cli tmux \
      python3 python3-pandas python3-matplotlib gnuradio ffmpeg-free
    ;;
  *arch*)
    # Untested.
    sudo pacman -Syu --needed --noconfirm \
      base-devel cmake git fftw mbedtls boost libconfig lksctp-tools zeromq yaml-cpp gtest \
      iproute2 iputils net-tools iperf3 tcpdump wireshark-cli tmux \
      python python-pandas python-matplotlib gnuradio ffmpeg
    ;;
  *)
    echo "Unsupported distro: ${ID}" >&2
    exit 1
    ;;
esac

echo "Dependencies installed."
