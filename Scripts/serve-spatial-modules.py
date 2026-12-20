"""Serve the three locally packaged spatial modules on loopback only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import hashlib
import plistlib
import threading

ROOT = Path(__file__).resolve().parent.parent
MODULES = [("scene", "Scene", 18767), ("pointcloud", "PointCloud", 18768), ("gcode", "GCode", 18769)]


def handler_for(name, data):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/" + name + ".orbit":
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
    return Handler


def main():
    servers = []
    try:
        for slug, name, port in MODULES:
            directory = ROOT / ".build" / ("modules-" + slug)
            catalog = plistlib.loads((directory / (name + ".plist")).read_bytes())
            data = (directory / "download" / (name + ".orbit")).read_bytes()
            url = f"http://127.0.0.1:{port}/{name}.orbit"
            if catalog["url"] != url or len(data) != catalog["size"] or hashlib.sha256(data).hexdigest() != catalog["sha256"]:
                raise ValueError(f"{name}: catalog does not match local package")
            servers.append(ThreadingHTTPServer(("127.0.0.1", port), handler_for(name, data)))
        for server in servers:
            threading.Thread(target=server.serve_forever, daemon=True).start()
        for _, name, port in MODULES:
            print(f"http://127.0.0.1:{port}/{name}.orbit", flush=True)
        print("Press Ctrl+C to stop.", flush=True)
        threading.Event().wait()
    except KeyboardInterrupt:
        pass
    finally:
        for server in servers:
            server.server_close()


if __name__ == "__main__":
    main()
