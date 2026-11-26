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
limactl start --name=srsran vm/srsran.yaml   # creates the VM and opens its desktop window
limactl shell srsran                         # terminal in the VM; then run the Linux steps above
```

Optional: `osacompile -o ~/Applications/"srsRAN VM.app" vm/srsRAN-VM.applescript` builds a launcher app.

The VM is arm64 on Apple Silicon and the Linux laptops are x86, so throughput numbers are not comparable across machines. Run all measurements for a comparison on the same machine.

## Versions

Everyone builds the versions pinned in [config/versions.env](config/versions.env). Change them only as a team.
