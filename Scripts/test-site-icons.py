"""Exercise the production favicon reader in headless WebKit and Chromium."""
import base64
import io
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from PIL import Image
from playwright.sync_api import sync_playwright

source = Path("Poyolu/SiteIcon.swift").read_text()
script = source.split('static let readIcon = #"""')[1].split('"""#')[0]


def icon(color, fmt="PNG"):
    data = io.BytesIO()
    Image.new("RGB", (32, 32), color).save(data, format=fmt)
    return data.getvalue()


def check(browser):
    page = browser.new_page()
    red = icon("red")
    blue = icon("blue", "ICO")
    assets = {
        "site.png": ("image/png", red),
        "large.png": ("image/png", red + bytes(524288)),
        "invalid.png": ("image/png", b"invalid"),
        "favicon.ico": ("image/x-icon", blue),
    }
    requests = []

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            name = self.path.lstrip("/")
            if self.headers.get("Sec-Fetch-Dest") == "empty":
                requests.append((name, self.headers.get("Cookie"), self.headers.get("Referer")))
            if name == "page":
                kind, data = "text/html", b"<html><head></head></html>"
            elif name in assets:
                kind, data = assets[name]
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    Thread(target=server.serve_forever, daemon=True).start()
    page.goto(f"http://127.0.0.1:{server.server_port}/page")
    page.evaluate("document.cookie='test=synthetic; path=/'")

    def read(markup):
        requests.clear()
        page.evaluate("html => document.head.innerHTML = html", markup)
        encoded = page.evaluate("async () => {" + script + "}")
        if encoded is None:
            return None
        image = Image.open(io.BytesIO(base64.b64decode(encoded, validate=True)))
        assert image.format == "PNG" and image.size == (64, 64)
        return image.convert("RGB").getpixel((32, 32))

    assert read('<link rel="shortcut icon" href="site.png">') == (255, 0, 0)
    assert requests == [("site.png", None, None)], requests
    assert read('<link rel="icon" href="/invalid.png"><link rel="apple-touch-icon" href="/site.png">') == (255, 0, 0)
    assert read('<link rel="icon" href="/large.png">') == (0, 0, 255)
    assert requests == [("large.png", None, None), ("favicon.ico", None, None)], requests
    assert read("") == (0, 0, 255)
    del assets["favicon.ico"]
    assert read('<link rel="icon" href="javascript:alert(1)">') is None
    assert requests == [("favicon.ico", None, None)], requests
    assert read('<link rel="icon" href="/invalid.png">') is None
    page.close()
    server.shutdown()
    server.server_close()


with sync_playwright() as pw:
    engine = os.getenv("ENGINE", "chromium")
    if engine == "webkit":
        browser = pw.webkit.launch(executable_path=pw.webkit.executable_path)
    else:
        browser = pw.chromium.launch(executable_path=os.getenv("CHROME_BIN", "/usr/bin/chromium"))
    try:
        check(browser)
        print(engine, "passed declared, alternate, ICO, oversized, missing, invalid and request privacy checks")
    finally:
        browser.close()
