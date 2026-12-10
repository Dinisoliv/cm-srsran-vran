#!/usr/bin/env bash
# T20: a web page and a video served from the core side, for the UE to load (measure_web.sh) or play in a demo.
# Usage: ./scripts/web_service.sh start|stop|status
# Serves $WEB_DIR (default /tmp/cm-web) on port 8080 of every core-side address, so the UE reaches it at
# http://10.45.0.1:8080/ (5G, or 4G on Open5GS) or http://172.16.0.1:8080/ (4G on srsEPC).
#
# The content is made on the first start with ffmpeg, so it holds nothing copyrighted:
#   index.html + style.css + app.js + 12 JPEG images, ~2.1 MB in all (close to a typical web page);
#   video/index.m3u8: 30 s of 720p test pattern at a constant 2.5 Mbit/s, in 2 s HLS segments.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

WEB_DIR="${WEB_DIR:-/tmp/cm-web}"
PORT="${PORT:-8080}"
PID_FILE="$WEB_DIR/server.pid"

running() { [ -r "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; }

make_content() {
  command -v ffmpeg >/dev/null || { echo "ffmpeg is missing: sudo apt install ffmpeg (or re-run scripts/setup.sh)" >&2; exit 1; }
  echo "Making the test page and video in $WEB_DIR (once, ~1 min)..."
  mkdir -p "$WEB_DIR/img" "$WEB_DIR/video"
  # Photos are noisy, so the noise keeps the JPEGs at a realistic size (~135 KB each) instead of a few KB.
  for i in $(seq -w 1 12); do
    ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1280x720:rate=25" -ss "$i" -frames:v 1 \
      -vf "noise=alls=20:allf=u" -q:v 5 "$WEB_DIR/img/photo$i.jpg"
  done
  # Constant bit rate (nal-hrd=cbr pads the stream), so every segment is ~2.5 Mbit/s × 2 s = ~625 KB.
  ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1280x720:rate=30" -t 30 \
    -c:v libx264 -preset veryfast -b:v 2500k -minrate 2500k -maxrate 2500k -bufsize 2500k \
    -x264-params nal-hrd=cbr -g 60 -keyint_min 60 -sc_threshold 0 -an \
    -f hls -hls_time 2 -hls_playlist_type vod -hls_segment_filename "$WEB_DIR/video/seg_%03d.ts" \
    "$WEB_DIR/video/index.m3u8"
  # CSS and JavaScript as a page would have them: ~60 KB and ~400 KB (random text, so it does not compress).
  python3 - "$WEB_DIR" <<'EOF'
import base64, os, sys
d = sys.argv[1]
open(f"{d}/style.css", "w").write("".join(f".c{i} {{ margin: {i % 16}px; color: #{i * 2654435761 % 0xFFFFFF:06x}; }}\n" for i in range(1500)))
open(f"{d}/app.js", "w").write("const data = \"" + base64.b64encode(os.urandom(300_000)).decode() + "\";\n")
imgs = "\n".join(f'<img src="img/photo{i:02d}.jpg" width="320" alt="test image {i}">' for i in range(1, 13))
filler = "\n".join(f"<p>Paragraph {i} of the test page served from the core side of the network.</p>" for i in range(300))
open(f"{d}/index.html", "w").write(f"""<!doctype html>
<html><head><meta charset="utf-8"><title>Core-side test page</title>
<link rel="stylesheet" href="style.css"><script src="app.js"></script></head>
<body><h1>Served from the core side (T20)</h1>
<p>Video: <a href="video/index.m3u8">video/index.m3u8</a> (HLS, 30 s, 720p, 2.5 Mbit/s)</p>
{imgs}
{filler}
</body></html>
""")
EOF
  echo "Content: $(cat "$WEB_DIR"/index.html "$WEB_DIR"/style.css "$WEB_DIR"/app.js "$WEB_DIR"/img/*.jpg | wc -c) bytes of page, $(du -sh "$WEB_DIR/video" | cut -f1) of video."
}

case "${1:-}" in
  start)
    if running; then echo "Already running (pid $(cat "$PID_FILE"))."; exit 0; fi
    [ -s "$WEB_DIR/video/index.m3u8" ] || make_content
    # HTTP/1.1, so a client keeps its connection open across requests as a browser does
    # (python's default, HTTP/1.0, closes it after every file).
    cat > "$WEB_DIR/server.py" <<'EOF'
import functools, http.server, socketserver, sys
class Handler(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *args): pass
class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):   # skip HTTPServer's getfqdn(), a DNS lookup that can hang before it listens
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "core", self.server_address[1]
Server(("0.0.0.0", int(sys.argv[2])), functools.partial(Handler, directory=sys.argv[1])).serve_forever()
EOF
    setsid nohup python3 "$WEB_DIR/server.py" "$WEB_DIR" "$PORT" > "$WEB_DIR/server.log" 2>&1 < /dev/null &
    echo $! > "$PID_FILE"
    sleep 1
    running || { echo "The web server did not start:" >&2; cat "$WEB_DIR/server.log" >&2; exit 1; }
    echo "Serving $WEB_DIR on port $PORT: http://<core address>:$PORT/ and /video/index.m3u8"
    ;;
  stop)
    running && kill "$(cat "$PID_FILE")"
    rm -f "$PID_FILE"
    echo "Stopped."
    ;;
  status)
    if running; then echo "Running (pid $(cat "$PID_FILE")), port $PORT, $WEB_DIR"; else echo "Not running."; exit 1; fi
    ;;
  *) echo "usage: $0 start|stop|status" >&2; exit 1 ;;
esac
