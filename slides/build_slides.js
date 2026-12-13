// T32: builds the pitch deck, slides/pitch.pptx, from the charts in analysis/charts/ (T30) and the numbers in the
// docs (T31: docs/t31_4g_vs_5g.md). Run: cd slides && npm install && npm run build
// Design is kept plain on purpose: one layout for content, one for title/section slides. Speaker notes on each slide.
const path = require("path");
const pptxgen = require("pptxgenjs");
const sizeOf = require("image-size");

const CHARTS = path.join(__dirname, "..", "analysis", "charts");
const OUT = path.join(__dirname, "pitch.pptx");

// Colours: dark navy for text and title slides; 4G blue and 5G orange as in the charts (analysis/common.py).
const NAVY = "1F2A44", TEXT = "333333", MUTED = "6B7280", LIGHT = "F3F4F6", LINE = "D1D5DB";
const BLUE = "2A78D6", ORANGE = "EB6834";
const FONT = "Calibri";

const pres = new pptxgen();
pres.layout = "LAYOUT_WIDE";   // 13.333 x 7.5 in
pres.title = "A virtual 4G and 5G network on one PC";
pres.theme = { headFontFace: FONT, bodyFontFace: FONT };
const W = 13.333, M = 0.5;

pres.defineSlideMaster({
  title: "CONTENT",
  background: { color: "FFFFFF" },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: M, y: 0.3, w: W - 2 * M, h: 0.85, fontFace: FONT,
      fontSize: 26, bold: true, color: NAVY, align: "left", valign: "middle", margin: 0 }, text: "" } },
    { text: { text: "4G/5G virtual RAN with srsRAN  ·  Comunicações Móveis 2026/27",
      options: { x: M, y: 7.0, w: 8, h: 0.3, fontFace: FONT, fontSize: 10, color: MUTED, margin: 0 } } },
  ],
  slideNumber: { x: W - M - 0.6, y: 7.0, w: 0.6, h: 0.3, fontFace: FONT, fontSize: 10, color: MUTED, align: "right" },
});
pres.defineSlideMaster({
  title: "DARK",
  background: { color: NAVY },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: M + 0.3, y: 2.2, w: W - 2 * M - 0.6, h: 1.4,
      fontFace: FONT, fontSize: 40, bold: true, color: "FFFFFF", align: "left", valign: "bottom", margin: 0 }, text: "" } },
    { placeholder: { options: { name: "body", type: "body", x: M + 0.3, y: 3.8, w: W - 2 * M - 0.6, h: 2.0,
      fontFace: FONT, fontSize: 18, color: "CBD5E1", valign: "top", margin: 0 }, text: "" } },
  ],
});

let section = "Pitch";
const sections = new Set();
function addSlide(master) {
  if (!sections.has(section)) { pres.addSection({ title: section }); sections.add(section); }
  return pres.addSlide({ masterName: master, sectionTitle: section });
}

function bulletRuns(items, size = 16) {
  return items.map((t, i) => ({
    text: t, options: { bullet: { indent: 18 }, breakLine: i < items.length - 1, paraSpaceAfter: 8, fontSize: size },
  }));
}

function addBullets(slide, items, box, size = 16) {
  slide.addText(bulletRuns(items, size), { ...box, isTextBox: true, fontFace: FONT, color: TEXT, valign: "top",
    margin: 0 });
}

// Place a chart PNG inside a box, keeping its aspect ratio, centred horizontally, at the top of the box.
function addChart(slide, name, box) {
  const file = path.join(CHARTS, name + ".png");
  const { width, height } = sizeOf(file);
  const ar = width / height;
  let w = box.w, h = w / ar;
  if (h > box.h) { h = box.h; w = h * ar; }
  slide.addImage({ path: file, x: box.x + (box.w - w) / 2, y: box.y, w, h, altText: name });
  return { x: box.x + (box.w - w) / 2, y: box.y, w, h };
}

const TOP = 1.3, BOTTOM = 6.85;

// One chart and its bullets: wide charts go on top with the bullets below; narrower ones on the left with the
// bullets on the right.
function chartSlide({ title, chart, bullets, notes, size }) {
  const s = addSlide("CONTENT");
  s.addText(title, { placeholder: "title" });
  const file = path.join(CHARTS, chart + ".png");
  const { width, height } = sizeOf(file);
  if (width / height >= 2.15) {
    const c = addChart(s, chart, { x: M, y: TOP, w: W - 2 * M, h: 4.1 });
    addBullets(s, bullets, { x: M + 0.2, y: c.y + c.h + 0.25, w: W - 2 * M - 0.4, h: BOTTOM - (c.y + c.h + 0.25) },
      size || 16);
  } else {
    const c = addChart(s, chart, { x: M, y: TOP, w: 7.9, h: BOTTOM - TOP });
    addBullets(s, bullets, { x: c.x + c.w + 0.4, y: TOP + 0.3, w: W - M - (c.x + c.w + 0.4), h: BOTTOM - TOP - 0.3 },
      size || 16);
  }
  if (notes) s.addNotes(notes);
  return s;
}

// Two charts side by side, bullets below.
function twoChartSlide({ title, charts, bullets, notes }) {
  const s = addSlide("CONTENT");
  s.addText(title, { placeholder: "title" });
  const colW = (W - 2 * M - 0.3) / 2;
  const a = addChart(s, charts[0], { x: M, y: TOP, w: colW, h: 3.6 });
  const b = addChart(s, charts[1], { x: M + colW + 0.3, y: TOP, w: colW, h: 3.6 });
  const y = Math.max(a.y + a.h, b.y + b.h) + 0.3;
  addBullets(s, bullets, { x: M + 0.2, y, w: W - 2 * M - 0.4, h: BOTTOM - y });
  if (notes) s.addNotes(notes);
  return s;
}

function table(slide, rows, opts) {
  const head = { bold: true, color: "FFFFFF", fill: { color: NAVY } };
  const data = rows.map((r, i) => r.map((cell, j) => ({
    text: cell,
    options: i === 0 ? head : { color: TEXT, bold: j === 0, fill: { color: i % 2 ? "FFFFFF" : LIGHT } },
  })));
  slide.addTable(data, { fontFace: FONT, fontSize: 14, border: { type: "solid", pt: 0.5, color: LINE },
    valign: "middle", margin: [4, 6, 4, 6], ...opts });
}

// ---------- 1. Title
{
  const s = addSlide("DARK");
  s.addText("A virtual 4G and 5G network on one PC", { placeholder: "title" });
  s.addText([
    { text: "srsRAN 4G and srsRAN Project, Open5GS and free5GC, a ZeroMQ radio: no radio hardware", options: { breakLine: true } },
    { text: " ", options: { breakLine: true } },
    { text: "Comunicações Móveis 2026/27  ·  Universidade de Aveiro  ·  December 2026" },
  ], { placeholder: "body" });
  s.addNotes("We built a complete 4G and 5G mobile network in software on ordinary Linux PCs, measured it, and compared 4G with 5G. About 10 minutes of results, then a live 5G demo.");
}

// ---------- 2. What we built
{
  const s = addSlide("CONTENT");
  s.addText("What we built: a whole mobile network in software", { placeholder: "title" });
  const boxes = [
    ["UE", "srsUE\n(SIM: IMSI, K, OPc)"],
    ["Radio", "ZeroMQ\n(samples over sockets)"],
    ["Base station", "4G eNB: srsRAN 4G\n5G gNB: srsRAN Project"],
    ["Core", "4G: srsEPC, Open5GS\n5G: Open5GS, free5GC"],
    ["Services", "iperf3, web, video,\nthe internet"],
  ];
  const bw = 2.15, gap = (W - 2 * M - 5 * bw) / 4, y = 1.6, bh = 1.45;
  boxes.forEach(([head, body], i) => {
    const x = M + i * (bw + gap);
    s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y, w: bw, h: bh, rectRadius: 0.08,
      fill: { color: i === 1 ? "FFF4EE" : LIGHT }, line: { color: i === 1 ? ORANGE : LINE, width: 1 } });
    s.addText([{ text: head, options: { bold: true, fontSize: 17, color: NAVY, breakLine: true } },
      { text: body, options: { fontSize: 13, color: TEXT } }],
      { x: x + 0.1, y: y + 0.1, w: bw - 0.2, h: bh - 0.2, isTextBox: true, fontFace: FONT, align: "center",
        valign: "middle", margin: 0 });
    if (i < 4) s.addShape(pres.shapes.LINE, { x: x + bw + 0.05, y: y + bh / 2, w: gap - 0.1, h: 0,
      line: { color: MUTED, width: 2, endArrowType: "triangle" } });
  });
  s.addText("S1AP / NGAP (signalling)  ·  GTP-U (user data)", { x: M + 2 * (bw + gap), y: y + bh + 0.1,
    w: 2 * bw + gap, h: 0.3, isTextBox: true, fontFace: FONT, fontSize: 12, color: MUTED, align: "center", margin: 0 });

  const cy = 3.75, cw = (W - 2 * M - 0.4) / 2, ch = 2.9;
  [[BLUE, "Required by the course", ["4G over ZeroMQ: srsUE, srsENB, srsEPC", "Attach captured and explained in Wireshark",
      "Ping and throughput measured"]],
   [ORANGE, "Our additions", ["5G standalone with Open5GS; free5GC as a second 5G core",
      "Radio experiments, channel noise, up to 6 UEs", "QoS flows, slices, CU/DU split, edge vs cloud, internet",
      "Runs native, in Docker and in a Mac VM"]]].forEach(([col, head, items], i) => {
    const x = M + i * (cw + 0.4);
    s.addShape(pres.shapes.RECTANGLE, { x, y: cy, w: cw, h: ch, fill: { color: "FFFFFF" }, line: { color: col, width: 1.5 } });
    s.addText(head, { x: x + 0.25, y: cy + 0.15, w: cw - 0.5, h: 0.45, isTextBox: true, fontFace: FONT, fontSize: 18,
      bold: true, color: col, margin: 0 });
    addBullets(s, items, { x: x + 0.25, y: cy + 0.7, w: cw - 0.5, h: ch - 0.85 });
  });
  s.addNotes("The course asked for 4G with ZeroMQ: the radio is replaced by sockets that carry the IQ samples. Everything else here is our addition: 5G SA, two 5G cores, radio and QoS experiments. The same scripts run on four different PCs.");
}

// ---------- 3. Reproducibility
chartSlide({
  title: "The same 4G baseline on four PCs, unless the CPU is throttled",
  chart: "reproducibility",
  bullets: [
    "TCP 31.7–32.8 Mbit/s down, 19.1–20.1 up on a Mac VM, Ubuntu native, Ubuntu in Docker (Core Ultra 7) and Fedora: within 3%",
    "In the powersave profile the same PC drops to 14.0 / 9.9 Mbit/s: the software radio needs the CPU",
    "One script per step (setup, build, start, measure); every run records its PC, versions and CPU profile",
  ],
  notes: "Same 4G cell, same scripts, four machines and three ways of running it. The numbers agree within 3 percent. The one outlier is our own: the power profile. In powersave the radio cannot keep up and throughput halves.",
});

// ---------- 4. Signalling
{
  const s = addSlide("CONTENT");
  s.addText("4G attach and 5G registration take about the same time", { placeholder: "title" });
  table(s, [
    ["", "4G (srsEPC)", "5G SA (Open5GS)"],
    ["Base station to core", "S1AP over SCTP", "NGAP over SCTP"],
    ["Core", "MME, HSS, SPGW; Diameter to the HSS (Open5GS)", "~10 functions over HTTP/2: 46 requests per registration"],
    ["Authentication", "Mutual, from K and OPc (Milenage)", "Same keys; the AUSF and UDM do it"],
    ["First message → data bearer", "~310 ms", "323 ms"],
    ["SIM from another network", "Attach reject #8, after asking the HSS", "Registration reject #95, before any lookup"],
    ["Cell announces another network", "eNB transmits; UEs get an RRC reject", "gNB never comes up"],
  ], { x: M, y: TOP + 0.1, w: W - 2 * M, colW: [3.3, 4.5, 4.53] });
  s.addText("Captures of both, message by message: docs/4g_attach.md, docs/5g_registration.md, docs/failures.md",
    { x: M, y: 6.35, w: W - 2 * M, h: 0.35, isTextBox: true, fontFace: FONT, fontSize: 12, color: MUTED, margin: 0 });
  s.addNotes("We captured the attach and the registration on both the radio and the core side. 5G's core is service based: about ten functions talking HTTP/2, 46 requests for one registration. End to end it still takes about the same time as 4G. The failure lab shows 5G rejecting a foreign SIM earlier, and a misconfigured gNB never starting its cell.");
}

// ---------- 5. T15
chartSlide({
  title: "4G vs 5G: bandwidth decides throughput, not the generation",
  chart: "t15_4g_vs_5g",
  bullets: [
    "Doubling the cell doubles TCP on both: 4G 32 → 64 Mbit/s, 5G 27 → 50 Mbit/s downlink (10 → 20 MHz)",
    "At the same bandwidth 4G leads the downlink and 5G the uplink; ping ~30 ms on both",
    "Same PC, MCS 28, no radio errors, srsUE as the UE for both: a comparison of this setup, not of the technologies",
  ],
  notes: "Same PC, same bandwidth, same MCS, no errors. The bandwidth decides. 4G is ahead in the downlink, which looks wrong for 5G: next slide explains why.",
});

// ---------- 6. 5G potential
chartSlide({
  title: "5G's lower downlink is a limit of srsUE, not of 5G",
  chart: "t15_5g_potential",
  bullets: [
    "srsUE needs the fallback grant (DCI 1_0): 96 of 106 PRB and 3 DMRS symbols. The formula gives 63.5 Mbit/s, the exact block we measured",
    "Full band and 1 DMRS symbol: 84 vs 4G's 75 Mbit/s on one layer, 168 vs 150 on two (hatched = calculated peaks)",
    "A real 100 MHz n78 cell with 256-QAM and 4 layers: ~2.4 Gbit/s, beyond srsUE over ZMQ and a PC's CPU",
  ],
  size: 15,
  notes: "We used the TBS formula from TS 38.214. It reproduces the transport block we saw in the gNB log exactly, 7941 bytes. Remove srsUE's two limits and 5G is ahead of 4G like for like. What makes real 5G fast, wide carriers, 256-QAM and MIMO, is out of reach here. These bars are calculated peaks, not measurements.",
});

// ---------- 7. Latency
chartSlide({
  title: "Latency is set by the scheduling-request period",
  chart: "t13_latency_sr",
  bullets: [
    "Every ping: ~19.5 ms fixed (ZMQ and processing) plus the wait for the UE's next scheduling-request slot",
    "SR period 20 ms: ~30 ms average; 5 ms: 23–24.5 ms",
    "Same mechanism and the same numbers in 4G and 5G",
  ],
  notes: "We followed one ping through every layer in the logs. The fixed part is about 19.5 ms. The rest is the UE waiting for its next chance to ask for uplink. Shorten the scheduling-request period and the average drops. 5G's shorter slots are not used in this setup.",
});

// ---------- 8. Noise
chartSlide({
  title: "Link adaptation works under noise, if the UE reports honestly",
  chart: "t17_noise",
  bullets: [
    "GNU Radio adds white noise inside the 5G link (10 MHz)",
    "Uplink, measured by the gNB: adapts cleanly down to 0 dB: ~29 → 10 → 4 Mbit/s at 22, 6 and 0 dB",
    "Downlink: srsUE always reports CQI 15, so the gNB must learn from errors (OLLA). With the default cap it fails below ~9 dB",
    "4G through GNU Radio is too slow to run in real time",
  ],
  size: 15,
  notes: "Lower SNR, lower MCS, lower throughput with the error rate kept low: that is link adaptation. The uplink is textbook. The downlink depends on the UE's feedback, and srsUE always says the channel is perfect, so the gNB only adapts from HARQ errors.",
});

// ---------- 9. Many UEs
twoChartSlide({
  title: "Five UEs saturate the cell; priority (ARP) protects one of them",
  charts: ["t16_saturation", "t16_priority"],
  bullets: [
    "6.5 Mbit/s per UE: at 5 UEs (29 Mbit/s in total) the cell is full and ping goes from 16 ms to 1.1 s",
    "UE1 with ARP priority 1 keeps 6.5 Mbit/s and 16 ms while the others queue",
    "Needed a srsUE patch: the second UE became a copy of the first",
  ],
  notes: "Up to six UEs through a GNU Radio broker. The cell saturates at about 29 Mbit/s. Past that point the queues fill and delay explodes. Give one subscriber a higher priority in the core and the gNB serves it first.",
});

// ---------- 10. Voice jitter
chartSlide({
  title: "Voice next to a download: 28 ms jitter, 1 ms with 5G QoS",
  chart: "voice_jitter",
  bullets: [
    "One QoS flow (5QI 9): voice waits behind the TCP download. 5G 28.4 ms, worse than 4G's 10.1 ms",
    "A 256 KB RLC queue in the gNB: 3.7 ms",
    "Voice in its own QoS flow (5QI 1, Open5GS PCC rule + srsUE patch): 1.3 ms; with both: 1.0 ms. TCP keeps ~50 Mbit/s",
  ],
  size: 15,
  notes: "A 64 kbit/s voice stream next to a TCP download. By default 5G is worse than 4G for voice. 5G has the tools to fix it: a dedicated QoS flow with 5QI 1, set up from a policy rule in the core, gets its own radio bearer that the gNB serves first.",
});

// ---------- 11. RLC queue
chartSlide({
  title: "The jitter is bufferbloat in the gNB's 6.2 MB RLC queue",
  chart: "rlc_queue",
  bullets: [
    "During a download the queue holds ~2.9 MB: ping under load 461 ms, voice jitter 27.7 ms",
    "256 KB (about the bandwidth-delay product): ping 25 ms, voice 3.8 ms, same TCP throughput (53 Mbit/s)",
    "64 KB is too small: TCP falls to 19 Mbit/s. srsRAN's default stays; RLC_QUEUE=256k is an option",
  ],
  notes: "We first blamed the core's tunnel interface. It was the RLC queue in the gNB. free5GC, which has no such interface, showed the same jitter. Shrinking the queue fixes the delay without costing throughput, until it gets too small.",
});

// ---------- 12. Slices and CU/DU
twoChartSlide({
  title: "Only in 5G: network slices and a split base station",
  charts: ["t26_slices", "t22_cu_du"],
  bullets: [
    "Two slices (SST 1 and SST 3): slice 2 held at 4.8 Mbit/s, slice 1 gets the rest (19.8). The core signals the cap; tc enforces it",
    "gNB split into CU + DU over F1: same ping and throughput, 12% more CPU (175% vs 157% of a core)",
  ],
  notes: "Two 5G-only features. Slices: each SIM is subscribed to one slice with its own data network and limit. The split: the open RAN way of building a base station, central unit and distributed unit talking F1. Same service, a little more CPU.",
});

// ---------- 13. Edge vs cloud
chartSlide({
  title: "+100 ms to the server makes a page 3–4× slower",
  chart: "t25_edge_cloud",
  bullets: [
    "A 2.1 MB page from a server next to the core (edge): 0.78 s on 4G, 0.56 s on 5G",
    "With 100 ms added (a cloud on another continent): 2.26 s and 2.00 s; video start 0.2–0.3 s → 1.2 s",
  ],
  notes: "A web page and HLS video served from the core side, with delay added to stand in for a server further away. The radio difference between 4G and 5G is small next to the distance. That is the case for edge computing.",
});

// ---------- 14. free5GC
chartSlide({
  title: "Two 5G cores: same data plane, slower signalling on free5GC",
  chart: "t29_free5gc",
  bullets: [
    "Data plane the same: TCP 53 / 54 Mbit/s down, 67 up; ping 29 / 28 ms",
    "Time in the core per registration: Open5GS ~30 ms; free5GC 262 ms cold, 79 ms warm",
    "free5GC asks the NRF for discovery and OAuth2 tokens on each registration; Open5GS goes through an SCP",
  ],
  notes: "We swapped the 5G core. User data runs the same. Registration does not: free5GC's functions look each other up in the NRF and fetch tokens, about 70 HTTP/2 requests cold. Tokens are cached when warm; discovery is not.",
});

// ---------- 15. Problems
{
  const s = addSlide("CONTENT");
  s.addText("Problems we found and fixed along the way", { placeholder: "title" });
  table(s, [
    ["Problem", "What it did", "What we did"],
    ["srsUE's tx_gain over ZMQ (the gNB ignores gains)", "5G uplink overloaded: SINR 0.6 dB, MCS 7", "tx_gain 50 → 1: MCS 28"],
    ["ogstun queue of 500 packets", "~1000 TCP retransmits per run", "Queue of 5000 packets"],
    ["srsUE bugs", "2nd UE a copy of the 1st; no second radio bearer", "Two srsUE patches"],
    ["srsUE reports CQI 15 always", "Downlink cannot adapt to noise", "Measured with the OLLA cap"],
    ["ZMQ radios in lock-step", "First traffic after start stalls", "Warm-up load before measuring"],
    ["AMBR not enforced", "Rate caps ignored", "tc on the core's interface"],
    ["6.2 MB RLC queue", "461 ms ping under load, 28 ms voice jitter", "256 KB option; 5QI 1 flow"],
  ], { x: M, y: TOP + 0.05, w: W - 2 * M, colW: [4.0, 4.4, 3.93], fontSize: 14 });
  s.addNotes("Most of our time went into these. Each one is documented with its cause and its fix in docs/. Several are limits of srsUE, the software UE, not of 4G or 5G.");
}

// ---------- 16. Conclusions
{
  const s = addSlide("CONTENT");
  s.addText("What we take from it", { placeholder: "title" });
  const items = [
    ["Bandwidth, not the generation, sets throughput here", "5G's lower downlink is srsUE's; the formula puts 5G ahead"],
    ["Latency is ~30 ms on both", "Set by the scheduling-request period"],
    ["5G's edge here is control, not speed", "QoS flows, slices, priority, the split; by default 5G was worse for voice"],
    ["Software 5G costs ~3× the CPU of 4G", "In a virtual RAN, compute is the resource to plan"],
    ["The core does not touch the data plane", "Its design sets the signalling time: 30 vs 260 ms"],
  ];
  const y0 = TOP + 0.05, rh = 0.88;
  items.forEach(([head, sub], i) => {
    const y = y0 + i * rh;
    s.addShape(pres.shapes.OVAL, { x: M, y: y + 0.1, w: 0.55, h: 0.55, fill: { color: i % 2 ? BLUE : ORANGE }, line: { type: "none" } });
    s.addText(String(i + 1), { x: M, y: y + 0.1, w: 0.55, h: 0.55, isTextBox: true, fontFace: FONT, fontSize: 18,
      bold: true, color: "FFFFFF", align: "center", valign: "middle", margin: 0 });
    s.addText([{ text: head, options: { bold: true, fontSize: 18, color: NAVY, breakLine: true } },
      { text: sub, options: { fontSize: 15, color: TEXT } }],
      { x: M + 0.8, y, w: 8.0, h: rh - 0.05, isTextBox: true, fontFace: FONT, valign: "middle", margin: 0 });
  });
  const dx = M + 9.1, dw = W - M - dx;
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: dx, y: y0 + 0.1, w: dw, h: 4.2, rectRadius: 0.1, fill: { color: NAVY }, line: { type: "none" } });
  s.addText([{ text: "Live demo: 5G", options: { bold: true, fontSize: 20, color: "FFFFFF", breakLine: true, paraSpaceAfter: 10 } },
    ...["Start the network, ping", "A web page from the internet", "iperf with the gNB's metrics", "Live noise: the MCS falls"]
      .map((t, i, a) => ({ text: t, options: { bullet: true, fontSize: 15, color: "E5E7EB", breakLine: i < a.length - 1, paraSpaceAfter: 6 } }))],
    { x: dx + 0.25, y: y0 + 0.3, w: dw - 0.5, h: 3.8, isTextBox: true, fontFace: FONT, valign: "top", margin: 0 });
  s.addNotes("Five things to take away. Then the live demo: we start the 5G network, ping, open a real web page from the UE, run iperf with the gNB metrics on screen, and add noise live to watch the MCS fall.");
}

// ---------- Backup
section = "Backup";
{
  const s = addSlide("DARK");
  s.addText("Backup", { placeholder: "title" });
  s.addText("More results, for questions", { placeholder: "body" });
}
chartSlide({
  title: "Throughput follows the MCS cap the same way in 4G and 5G",
  chart: "t15_mcs_cap",
  bullets: ["10 MHz, TCP downlink: MCS 28 → 20 → 10 → 5 gives 4G 32.3 → 17.1 → 6.9 → 3.7 and 5G 26.7 → 15.7 → 6.4 → 3.4 Mbit/s",
    "Uplink at MCS 28: 5G 32.6, 4G 19.3 Mbit/s (16-QAM); the curves match below that"],
});
chartSlide({
  title: "CPU: the software radio uses it, the core does not",
  chart: "t18_cpu",
  bullets: ["TCP test: 5G gNB ~1.8 cores, srsUE 1.6; 4G eNB 0.6, srsUE 0.7",
    "Cores: srsEPC 3–4%, Open5GS UPF 2–6%, AMF and SMF ~0%",
    "Default cells: 4G 10 MHz, 5G 20 MHz; the gNB's cost follows the cell size more than the traffic"],
});
chartSlide({
  title: "5G uplink: srsUE's tx_gain overloaded the gNB",
  chart: "t10_uplink_gain",
  bullets: ["srsUE multiplies its samples by 10^(gain/20); the gNB's ZMQ radio ignores gains",
    "tx_gain 50: SINR 0.6 dB, MCS 7. tx_gain 1: highest SINR, MCS 28"],
});
chartSlide({
  title: "The AMBR is signalled but not enforced; tc holds the cap",
  chart: "t21_qos_cap",
  bullets: ["AMBR of 10 Mbit/s in Open5GS only: 51.2 / 49.4 Mbit/s, no cap",
    "tc at 10 Mbit/s: 9.6 / 8.9; at 5 Mbit/s: 4.8 / 4.8, ping unchanged"],
});
chartSlide({
  title: "4G on Open5GS vs srsEPC: the core barely matters",
  chart: "t19_core_4g",
  bullets: ["Same PC: TCP −0.9% down, −3.1% up, ping +2.5 ms on Open5GS",
    "Open5GS runs the same SMF and UPF for 4G and 5G"],
});
chartSlide({
  title: "4G throughput is flat across the UE's tx_gain",
  chart: "t24_gain_sweep",
  bullets: ["tx_gain 80 → 1 dB: uplink SNR stays at ~109 dB, MCS and TCP unchanged (~19 / ~32 Mbit/s)",
    "Unlike 5G, the 4G eNB's ZMQ path is not overloaded"],
});
chartSlide({
  title: "Web and video: 5G at 20 MHz loads the page in ~0.5 s",
  chart: "t20_web",
  bullets: ["Page load: 5G 20 MHz 526 ms; at 10 MHz 4G 756 ms and 5G 788 ms",
    "Video start (HLS, first 2 s segment): 214 ms on 5G 20 MHz, ~300 ms at 10 MHz"],
});

pres.writeFile({ fileName: OUT }).then(f => console.log("wrote", f));
