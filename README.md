# 5G / 4G Virtual RAN with srsRAN

srsRAN 4G and 5G running over ZeroMQ virtual radios, with Open5GS as the 5G core. See [PROJECT_PLAN.md](PROJECT_PLAN.md) for the plan and task list.

## Setup

### Linux (Ubuntu 24.04 recommended)

Run the scripts directly on your machine:

```bash
./scripts/setup.sh            # T1: dependencies (apt; dnf/pacman branches are untested)
./scripts/build_srsran4g.sh   # T2: srsRAN 4G with ZMQ, version from config/versions.env
```

### macOS

srsRAN needs Linux, so a Mac runs an Ubuntu 24.04 VM with [Lima](https://lima-vm.io). The repo is mounted inside the VM at the same path.

```bash
brew install lima
# Run from the repo root: creates the VM, mounts this repo writable, opens the desktop window
limactl start --name=srsran vm/srsran.yaml --set '.mounts=[{"location":"'"$PWD"'","writable":true}]'
limactl shell srsran                         # terminal in the VM; then run the Linux steps above
```

Optional: `osacompile -o ~/Applications/"srsRAN VM.app" vm/srsRAN-VM.applescript` builds a launcher app.

The VM is arm64 on Apple Silicon and the Linux laptops are x86, so throughput numbers are not comparable across machines. Run all measurements for a comparison on the same machine.

## Running 4G (srsEPC + srsENB + srsUE over ZMQ)

```bash
./scripts/start_4g.sh                      # prints "Network attach successful. IP: 172.16.0.2"
sudo ip netns exec ue1 ping 172.16.0.1     # UE -> core, through the radio link
./scripts/stop_4g.sh
```

Configs are in [config/4g/](config/4g/): the srsRAN defaults with the ZMQ radio enabled on the eNB and UE, the UE in network namespace `ue1`, and eNB MAC and S1AP captures on. The subscriber is `ue2` in `user_db.csv`, matching the `[usim]` section of `ue.conf`.

Logs go to `/tmp/srsran-4g/*.out` (console) and `/tmp/{epc,enb,ue}.log`; captures to `/tmp/enb_mac.pcap` and `/tmp/enb_s1ap.pcap`.

**First run is slow.** srsRAN times FFT algorithms on a new machine and saves the result in `/root/.srsran_fftwisdom` only on a clean stop. On the arm64 VM this took about 20 minutes per program; after that, start to attach takes about 8 seconds. Run the first time with `ATTACH_TIMEOUT=3600 ./scripts/start_4g.sh`, then stop with `stop_4g.sh` (not `kill -9`), and repeat once if the eNB still stalls at startup.

## Versions

Everyone builds the versions pinned in [config/versions.env](config/versions.env). Change them only as a team.
