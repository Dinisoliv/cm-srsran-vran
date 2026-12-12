# Estado do projeto: rede 4G/5G virtual com srsRAN

Comunicações Móveis, Universidade de Aveiro, 2026/27. Ponto de situação para a sessão de trabalho com os professores (10 dez 2026).

Mais detalhe: [PROJECT_PLAN.md](PROJECT_PLAN.md) (plano e tarefas), [README.md](README.md) (comandos) e as notas em [docs/](docs/).

---

## 1. Objetivo

Montar uma rede móvel **4G e 5G completa, só em software, num PC Linux, sem hardware de rádio**. Com essa rede:

- ligar telemóveis simulados (UEs) e dar-lhes acesso IP;
- capturar e explicar as mensagens de sinalização (Wireshark);
- medir o desempenho (latência e débito) e comparar 4G com 5G em condições justas.

O enunciado pede 4G com ZeroMQ e sugere Open5GS como extra. **O 5G SA, as experiências rádio, o multi-UE e a comparação são acrescentos nossos.**

---

## 2. Arquitetura

```
[UE: srsUE] ──ZMQ (rádio virtual)──► [eNB 4G / gNB 5G] ──S1AP / NGAP (SCTP)──► [Núcleo: srsEPC / Open5GS]
                                                        ──GTP-U (dados)────────► [Núcleo] ──► servidor de teste
```

| Bloco | 4G | 5G SA |
|---|---|---|
| Telemóvel (UE) | `srsue` (srsRAN 4G) | `srsue` (srsRAN 4G, em modo 5G SA) |
| Estação base | `srsenb` (srsRAN 4G) | `gnb` (srsRAN Project) |
| Núcleo | `srsepc` (MME, HSS, SPGW num só programa) | Open5GS (AMF, SMF, UPF, AUSF, UDM, NRF, ...) + MongoDB |
| Célula de base | 10 MHz (50 PRB) | Banda 3 FDD, 20 MHz, SCS 15 kHz |
| IP do UE | `172.16.0.2` | `10.45.0.x` |

Rede de teste: PLMN 001/01, TAC 7, o mesmo SIM (IMSI `001010123456780`) em 4G e 5G.

Versões fixas para todo o grupo em [config/versions.env](config/versions.env): srsRAN 4G `release_23_11`, srsRAN Project `release_25_10`, Open5GS 2.8.0.

---

## 3. Como funciona sem hardware

- **O ZeroMQ substitui a antena.** Em vez de irem para um SDR, as amostras I/Q vão por TCP local (portas 2000/2001) entre a estação base e o UE. Toda a pilha rádio (PHY, MAC, RLC, PDCP, RRC) corre como numa rede real; só falta a antena.
- **Cada UE vive num *network namespace*** (`ue1`, `ue2`). Comporta-se como um computador separado dentro do PC, por isso o tráfego de teste passa mesmo pela rádio simulada:
  ```bash
  sudo ip netns exec ue1 ping 10.45.0.1      # UE → rádio → gNB → GTP-U → UPF
  ```
- **GNU Radio** fica a meio da ligação ZMQ: mostra o espectro do sinal LTE ([gnuradio/zmq_broker.grc](gnuradio/zmq_broker.grc)) e, no multi-UE, copia o downlink para até seis UEs e junta os seus uplinks ([gnuradio/multi_ue_broker.py](gnuradio/multi_ue_broker.py); [gnuradio/multi_ue_broker.grc](gnuradio/multi_ue_broker.grc) é a versão de dois UEs para o GNU Radio Companion).
- **Tudo automatizado em scripts:** instalar, compilar, configurar o núcleo, arrancar/parar 4G e 5G, medir, correr experiências.

---

## 4. O que está feito

Das 32 tarefas do plano, **14 concluídas e 2 parciais**. O caminho crítico está feito até às experiências (T15); faltam a análise (T30), a comparação final (T31) e a apresentação (T32).

### 4.1 Instalação e compilação (T1–T4)

| O quê | Como |
|---|---|
| Dependências | [`scripts/setup.sh`](scripts/setup.sh) deteta a distribuição (apt, dnf, pacman) |
| srsRAN 4G com ZMQ | [`scripts/build_srsran4g.sh`](scripts/build_srsran4g.sh): compila a versão fixada, aplica o nosso patch multi-UE e confirma que o *plugin* ZMQ está ativo |
| gNB 5G com ZMQ | [`scripts/build_srsran_project.sh`](scripts/build_srsran_project.sh): pára logo se o CMake não encontrar o ZeroMQ |
| Open5GS + MongoDB | Nativo (Ubuntu 24.04) ou **em Docker** ([docker/compose.yaml](docker/compose.yaml)) quando não há pacotes |

| Plataforma | Como | Estado |
|---|---|---|
| Ubuntu 24.04 (x86) | Tudo nativo | Testado |
| Ubuntu 26.04 (x86) | Núcleo Open5GS em Docker | Testado |
| macOS (Apple Silicon) | VM Ubuntu com Lima ([vm/srsran.yaml](vm/srsran.yaml)) | Testado |
| Fedora 42 (x86) | Núcleo em Docker; ajustes em 4.8 | Testado: 4G e 5G de ponta a ponta |

### 4.2 Redes 4G e 5G a funcionar (T5, T6, T8, T9)

- **4G:** `./scripts/start_4g.sh` arranca EPC, eNB e UE e espera por `Network attach successful. IP: 172.16.0.2` (~8 s).
- **5G SA:** o Open5GS está configurado por script (PLMN, TAC, SIM no MongoDB). `./scripts/start_5g.sh` arranca gNB e UE e espera por `PDU Session Establishment successful`.

### 4.3 Sinalização capturada e explicada (T11, T12)

Capturas dos dois lados (rádio e núcleo) da mesma execução, explicadas mensagem a mensagem, com capturas de ecrã anotadas do Wireshark:

- **Attach 4G** ([docs/4g_attach.md](docs/4g_attach.md)): acesso aleatório, RRC, identificação (IMSI), autenticação AKA, Security Mode, bearer, IP.
- **Registo 5G** ([docs/5g_registration.md](docs/5g_registration.md)), em 11 fases: NG Setup, SIB1 e acesso aleatório, Registration Request com SUCI, 5G-AKA entre AMF/AUSF/UDM, segurança NAS, Registration Accept, sessão PDU (SMF↔UPF por PFCP), túnel GTP-U, dados. Inclui as mensagens SBI (HTTP/2) entre as funções do núcleo e uma comparação com o attach 4G.

- **Laboratório de falhas** (T23, [docs/failures.md](docs/failures.md), `./scripts/failure_lab.sh`): um parâmetro errado de cada vez, em 5G e 4G, com capturas anotadas em `captures/`. K ou OPc errados: é o UE que recusa a rede (*Authentication failure*, MAC failure) e as duas falhas são indistinguíveis. IMSI desconhecido: *Registration reject* #7 (5G) / *Attach reject* #8 (4G, depois de o HSS responder 5001). SIM de outra rede: #95 em 5G (o AMF não encontra a rede de origem), #8 em 4G. Célula com PLMN errado: o núcleo recusa a estação base (NG/S1 Setup Failure); em 4G o eNB arranca na mesma e rejeita o UE na camada RRC.

### 4.4 Medições de base (T7, T10)

[`scripts/measure.sh`](scripts/measure.sh): 100 pings e 3 × 20 s de TCP em cada sentido (iperf3). Guarda os dados em bruto, um `summary.csv` e um `meta.txt` (máquina, CPU, versões, perfil de energia) em `results/`.

| Mesmo portátil (i7-1355U) | 4G (10 MHz, srsEPC) | 5G (20 MHz, Open5GS) |
|---|---|---|
| Ping médio | 31,8 ms | 29,7 ms |
| TCP downlink | 31,7 Mbps | 50,7 Mbps |
| TCP uplink | 19,6 Mbps | 47,8 Mbps |

Atenção: aqui as células têm larguras de banda diferentes. A comparação justa está em 4.6.

### 4.5 Problemas encontrados e explicados (T10, T24)

1. **Uplink 5G lento (~9 Mbps)** ([docs/5g_uplink_gain.md](docs/5g_uplink_gain.md)). Com ZMQ, o `tx_gain` do UE multiplica as amostras e o gNB ignora o seu ganho de receção: o sinal chegava saturado (SINR 0,6 dB, MCS 7). Com `tx_gain = 1`: SINR 42,6 dB, MCS 28 e **uplink ~5× mais rápido**.
2. **~1000 retransmissões TCP no downlink 5G.** Não são erros de rádio: é a fila de 500 pacotes da interface `ogstun` do Open5GS que transborda. O `start_5g.sh` passa agora a fila para 5000 pacotes.
3. **E o 4G tem o mesmo problema de ganho?** Não ([docs/4g_gain_sweep.md](docs/4g_gain_sweep.md)). Um varrimento de 80 a 1 dB não mudou nada (SNR ~109 dB, MCS igual), porque o srsRAN 4G passa as amostras em vírgula flutuante sem as cortar.

### 4.6 Experiências rádio e comparação justa (T15)

[docs/t15_radio_experiments.md](docs/t15_radio_experiments.md): 13 configurações seguidas com [`scripts/t15_experiments.sh`](scripts/t15_experiments.sh).

- **Largura de banda:** o débito cresce na proporção da largura de banda (4G: 15 → 32 → 64 Mbps a 5/10/20 MHz). O MCS está sempre no máximo, porque o canal ZMQ não tem ruído.
- **Limite de MCS** (simula um UE mais longe da célula): a 10 MHz, o 4G DL passa de 32,3 Mbps (MCS 28) para 17,1 (MCS 20), 6,9 (MCS 10) e 3,7 Mbps (MCS 5, QPSK).
- **64-QAM no uplink 4G** (desligado em `sib.conf`): +44% de uplink (19,3 → 27,7 Mbps).

**4G vs 5G à mesma largura de banda:**

| | 4G 10 MHz | 5G 10 MHz | 4G 20 MHz | 5G 20 MHz |
|---|---|---|---|---|
| TCP DL (Mbps) | 32,3 | 26,7 | 64,1 | 49,9 |
| TCP UL (Mbps) | 19,3 (27,7 com 64-QAM) | 32,6 | 43,6 | 46,5 |
| Ping médio (ms) | 30,0 | 27,2 | 32,4 | 30,0 |

- **Downlink: o 4G ganha** (~20–30%). O srsUE só descodifica o formato de DCI de *fallback* (1_0), que usa menos PRBs e símbolos por slot.
- **Uplink: o 5G ganha**, mesmo contra o 4G com 64-QAM.
- **A latência (~30 ms) é igual em tudo:** vem do ZMQ e do srsUE, não da geração.

São resultados desta montagem (ZMQ, srsUE, um PC), não de 4G vs 5G em geral: os ganhos reais do 5G (portadoras largas, 256-QAM, MIMO, slots curtos) não estão disponíveis aqui.

### 4.7 Vários UEs na mesma célula 5G: saturação e prioridade (T16)

[docs/5g_multi_ue.md](docs/5g_multi_ue.md): até seis srsUE (`NUM_UES=6 ./scripts/start_5g_multi_ue.sh`), cada um com o seu SIM, IP e namespace, ligados ao mesmo gNB através de um *broker* GNU Radio.

- **Encontrámos um bug no srsUE:** usa sempre o preâmbulo 0 e um `rand()` sem semente, por isso os UEs enviavam a mesma identidade e o gNB via um UE só (um "clone"). O nosso patch ([config/patches/srsran4g_nr_multi_ue.patch](config/patches/srsran4g_nr_multi_ue.patch)) corrige-o.
- **Ponto de saturação** (`saturation_sweep_5g.sh`, 6 Mbps UDP por UE, 10 MHz): até 4 UEs cada um recebe o que pede com ping de 16 ms; com 5 a célula enche (~29 Mbps no total) e o ping salta para ~1,1 s (3,3 s com 6). Com esta sobrecarga a saturação vê-se no atraso, não nas perdas: o gNB põe em fila (com sobrecarga maior também perde pacotes).
- **Prioridade:** com `qos_priority.sh` um UE fica com ARP 1 no Open5GS; o escalonador do gNB (QoS-aware por omissão) dá-lhe prioridade. Com 5 UEs esse UE mantém 6,5 Mbps e 16 ms enquanto os outros esperam mais de um segundo; com 6, só se os outros tiverem ARP 15 (com ARP 8 também ele chega a ~1,2 s).
- **UEs parados** não custam nada à célula, só CPU.

### 4.8 Adaptação a Fedora 42 e medições neste PC

O projeto foi pensado para Ubuntu. Para correr em Fedora 42 (kernel 6.19) foi preciso:

| Problema | Solução |
|---|---|
| Não há pacotes Open5GS/MongoDB para Fedora | Usar o núcleo em Docker |
| SELinux impedia os contentores de ler os ficheiros de configuração | Opção `:z` nos volumes em `docker/compose.yaml` |
| `srsenb` não encontrava `libsrsran_rf.so.0` (o Fedora instala em `/usr/local/lib64` e não procura bibliotecas aí) | Os scripts de compilação acrescentam esse caminho a `/etc/ld.so.conf.d/` |
| MongoDB 8 recusa arrancar em kernels Linux 6.19+ ([SERVER-121912](https://jira.mongodb.org/browse/SERVER-121912)) | Versão configurável; no Fedora usa-se a 7.0 |

Medições num i7-12700H com Fedora 42:

| | 4G, perfil *balanced* ([dados](results/4g/20261209-191751/summary.csv)) | 4G, perfil *powersave* ([dados](results/4g/20261209-191050/summary.csv)) | 5G, perfil *powersave* ([dados](results/5g/20261209-190742/summary.csv)) |
|---|---|---|---|
| Ping médio | 32,0 ms | 51,0 ms | 29,8 ms |
| TCP downlink | 32,8 Mbps | 14,0 Mbps | 52,5 Mbps |
| TCP uplink | 20,1 Mbps | 9,9 Mbps | 63,1 Mbps |

- **Com o perfil *balanced*, o 4G dá os mesmos valores dos outros três PCs.**
- **Em *powersave*, o 4G cai para menos de metade e a latência sobe 60%.** O rádio ZMQ é processado em tempo real pelo CPU; se o CPU baixa a frequência, o débito cai. Por isso o `measure.sh` regista agora o perfil de energia no `meta.txt`.
- O 5G confirma os valores do outro portátil. Esta corrida é anterior ao aumento da fila do `ogstun`, por isso ainda tem ~1100 retransmissões no downlink.

### 4.9 Scripts (T14, parcial)

Já existem `start_4g.sh`, `stop_4g.sh`, `start_5g.sh`, `stop_5g.sh`, `start_5g_multi_ue.sh`, `measure.sh`, `measure_multi_ue.sh`, `gain_sweep_4g.sh` e `t15_experiments.sh`. Faltam `test.sh` (verificação de ponta a ponta) e `demo.sh` (demo com um só comando).

---

## 5. O que falta (até 16/17 dez)

| ID | Tarefa | Prioridade |
|---|---|---|
| T30 | Análise em Python (pandas, matplotlib), tabelas e gráficos | Caminho crítico |
| T31 | Comparação 4G vs 5G e conclusões | Caminho crítico |
| T32 | Slides, demo ensaiada com gravação de reserva, apresentação | Caminho crítico |
| T14 | `test.sh` e `demo.sh` | Alta (para a demo) |
| T18 | UDP a débito fixo (jitter, perdas) e uso de CPU no `measure.sh` | Alta |
| T19 | 4G no núcleo Open5GS em vez do srsEPC (tira a última diferença na comparação) | Média |
| T13 | Estudo dos logs das camadas rádio | Média |
| T20–T29 | Extras: serviço web/vídeo, limite QoS, CU/DU, *edge* vs *cloud*, *slicing*, Grafana, RIC, free5GC | Se houver tempo |

---

## 6. Demonstração rápida (se pedirem)

```bash
./scripts/start_5g.sh                          # gNB + UE; espera pela sessão PDU
sudo ip netns exec ue1 ping -c 5 10.45.0.1     # UE → UPF pela rádio simulada
./scripts/stop_5g.sh
```

Para 4G: `./scripts/start_4g.sh`, `sudo ip netns exec ue1 ping 172.16.0.1`, `./scripts/stop_4g.sh`. 4G e 5G não correm ao mesmo tempo (mesmas portas ZMQ e mesmo namespace). Num portátil, ligar à corrente e pôr o perfil de energia em *balanced*.

---

## 7. Questões para discutir com os professores

- A comparação 4G vs 5G à mesma largura de banda (4.6) chega, ou devemos também pôr o 4G no Open5GS (T19) para usar o mesmo núcleo?
- O 4G ganha no downlink por uma limitação do srsUE (DCI de *fallback*). Como apresentar isto sem parecer que "o 4G é melhor que o 5G"?
- Para a nota, o que pesa mais: a análise de protocolos (capturas explicadas) ou as experiências de desempenho?
- Que extras valem mais a pena na semana que falta: demo com vídeo/web, CU/DU, laboratório de falhas, ou mais UEs?
