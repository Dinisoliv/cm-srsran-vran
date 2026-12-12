# free5GC config (T29)

free5GC v4.3.0's `config/*cfg.yaml`, changed so that `config/5g/gnb.yaml`, `config/5g/ue.conf` and `config/5g/subscriber.env` work unchanged. `scripts/start_free5gc.sh` passes these files to the NFs in `~/free5gc/bin`.

| File | Change from upstream |
|---|---|
| all | PLMN 208/93 → 001/01 (AMF, SMF, AUSF, NSSF, NRF) |
| `amfcfg.yaml` | TAC 1 → 7; slices SST 1 SD 010203 and 112233 → SST 1 with no SD |
| `nssfcfg.yaml` | supported slices in our PLMN → SST 1 with no SD |
| `smfcfg.yaml` | one slice (SST 1, no SD) and one pool, 10.60.0.0/16; no static pool |
| `upfcfg.yaml` | one DNN pool (10.60.0.0/16); the second (10.61.0.0/16) removed |

Addresses are upstream's: AMF NGAP `127.0.0.18:38412`, UPF N3 and PFCP `127.0.0.8`, NRF `127.0.0.10:8000`, the other NFs on `127.0.0.x:8000`, webconsole on `:5000`. MongoDB is the one Open5GS uses (`127.0.0.1:27017`), with its own database, `free5gc`.

To compare with upstream: `diff ~/free5gc/config/amfcfg.yaml config/free5gc/amfcfg.yaml`.
