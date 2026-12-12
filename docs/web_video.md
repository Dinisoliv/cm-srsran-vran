# Web page and video from the core side (T20)

How long a UE takes to load a web page and to start a video, on 4G and 5G, from a server on the core side of the network. These are times a user notices, instead of the Mbit/s of iperf3.

## The service

```bash
./scripts/web_service.sh start     # first start makes the content with ffmpeg (~5 s)
./scripts/web_service.sh stop
```

A small Python web server (HTTP/1.1, so a client reuses its connections as a browser does) serves `/tmp/cm-web` on port 8080 of every core-side address: `http://10.45.0.1:8080/` for 5G (and 4G on Open5GS), `http://172.16.0.1:8080/` for 4G on srsEPC. The content is generated, so nothing in it is copyrighted:

| Content | Files | Size |
|---|---|---|
| Web page | `index.html`, `style.css`, `app.js`, 12 JPEG images (1280×720) | 2.1 MB, close to a typical web page |
| Video | `video/index.m3u8` + 15 HLS segments of 2 s: 30 s of 720p test pattern, H.264 at a constant 2.5 Mbit/s | 9.7 MB |

In the demo (`demo.sh`), the UE shell can fetch it like this:

```bash
curl -o /dev/null -w "%{time_total} s\n" http://10.45.0.1:8080/index.html
curl -s http://10.45.0.1:8080/video/index.m3u8
```

## Method

`./scripts/measure_web.sh <label>` with the network up (5G: `SERVER_IP=10.45.0.1`). 10 runs, each from inside the UE's namespace with new TCP connections, as on a first visit:

| Metric | What is timed |
|---|---|
| Page load | `index.html`, then its 14 files over up to 6 parallel connections (as a browser does) |
| Video start | The HLS playlist, then the first 2 s segment: the earliest a player can start |
| Whole video | The playlist and all 15 segments, one after another |

Results in [`results/web/`](../results/web/): `times.csv` has every run, `summary.csv` the medians. Mac (Apple Silicon) with the Lima VM, same as the other 5G runs on this machine. 5G at 10 MHz uses T15's settings (11.52 MHz sample rate, CORESET#0 index 6), so 4G and 5G can be compared at the same bandwidth.

## Results

Medians of 10 runs (min–max in brackets). Ping to the server: 28–29 ms in all three.

| Network | Page load (2.1 MB) | Video start | Whole video (30 s) | Video vs. real time |
|---|---|---|---|---|
| 5G, 20 MHz | **526 ms** (486–554) | **214 ms** (189–257) | 1.78 s | 17× faster |
| 5G, 10 MHz | 788 ms (773–801) | 302 ms (272–328) | 3.18 s | 9× faster |
| 4G, 10 MHz | 756 ms (717–839) | 309 ms (285–327) | 2.82 s | 11× faster |

- **Bandwidth decides.** 5G at 20 MHz loads the page 30% faster than 4G at 10 MHz, because it has twice the cell. At the same 10 MHz, 4G and 5G are within 5% for page and video start, and 4G downloads the whole video 11% faster. That matches T15 (4G 32.3 vs. 5G 26.7 Mbit/s TCP downlink at 10 MHz, [t15_radio_experiments.md](t15_radio_experiments.md)).
- **Latency sets the floor.** The page needs several round trips (TCP handshake, then `index.html`, then the files), so at 28 ms per round trip about 100–150 ms of every load is waiting, not transferring. A faster cell does not remove that part.
- **Video never stalls here.** Every network downloads the video 9–17 times faster than it plays (2.5 Mbit/s against 25–44 Mbit/s), and a player can start in about 0.2–0.3 s.
- **The runs are steady**: page load varies by about ±5% between runs, since the ZMQ link has no noise or other users.

All numbers come from this machine; the radio runs in software, so a faster PC gives higher rates (compare with the T15 numbers from Dinis's laptop only as ratios).
