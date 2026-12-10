# Open5GS core (5G, and the 4G functions for CORE=open5gs) in a container, for hosts without an Open5GS package (e.g. Ubuntu 26.04).
# Same packages as scripts/install_open5gs.sh: Ubuntu 24.04 and ppa:open5gs/latest.
# Built and run by docker/compose.yaml; one container per network function.
FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends software-properties-common gpg-agent iproute2 \
 && add-apt-repository -y ppa:open5gs/latest \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      open5gs-nrf open5gs-scp open5gs-amf open5gs-smf open5gs-upf open5gs-ausf \
      open5gs-udm open5gs-udr open5gs-pcf open5gs-nssf open5gs-bsf \
      open5gs-mme open5gs-sgwc open5gs-sgwu open5gs-hss open5gs-pcrf \
 && rm -rf /var/lib/apt/lists/*

COPY --chmod=755 upf-entrypoint.sh /usr/local/bin/upf-entrypoint.sh
