import json
import os
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from types import SimpleNamespace
from unittest.mock import patch

import dino_browser
from dino_browser import Dino


class _MockHandler(BaseHTTPRequestHandler):
    seen = []

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def do_DELETE(self):
        self._handle("DELETE")

    def _handle(self, method):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b""
        body = json.loads(raw.decode("utf-8")) if raw else None
        _MockHandler.seen.append(
            {
                "method": method,
                "path": self.path,
                "auth": self.headers.get("Authorization"),
                "body": body,
            }
        )
        if self.path == "/fail" or "elementId=err" in self.path:
            self.send_response(401)
            self.end_headers()
            self.wfile.write(b'{"error":"Unauthorized"}')
            return
        if self.path.startswith("/pdf"):
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.end_headers()
            self.wfile.write(b"%PDF-1.4")
            return
        if self.path.startswith("/screenshot"):
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.end_headers()
            self.wfile.write(b"PNG_BYTES")
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"success": True, "result": "ok"}).encode("utf-8"))

    def log_message(self, format, *args):
        return


class DinoPythonSDKTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = HTTPServer(("127.0.0.1", 0), _MockHandler)
        cls.port = cls.server.server_address[1]
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def test_lazy_proxy_does_not_instantiate_on_import(self):
        self.assertIsNone(dino_browser.dino._instance)

    def test_explicit_port_bypasses_socket_autodiscovery(self):
        with patch.object(Dino, "_resolve_socket_path", return_value="/tmp/should-not-use.sock"):
            client = Dino(port=self.port, token="t")
            self.assertIsNone(client.socket_path)
            self.assertEqual(client.port, self.port)

    def test_start_worker_parses_socket_and_http_port(self):
        fake_res = SimpleNamespace(stdout="[dino] HTTP: http://127.0.0.1:9455\n[dino] Socket: /tmp/w1.sock\n")
        with patch("subprocess.run", return_value=fake_res), patch.object(Dino, "_resolve_binary", return_value="/usr/local/bin/dino"):
            client = Dino.start_worker(profile="p1")
            self.assertEqual(client.port, 9455)
            self.assertEqual(client.socket_path, "/tmp/w1.sock")

    def test_client_requests_rest_parity_and_error_handling(self):
        _MockHandler.seen.clear()
        client = Dino(host="127.0.0.1", port=self.port, socket_path="/nonexistent/sock", token="py-tok")
        self.assertEqual(client.status()["result"], "ok")
        client.goto("https://example.com")
        client.click("e1", native=True, wait=True)
        client.select("e2", value="v1")
        client.snapshot(mode="json", viewport_only=True, coords=True, limit=10)
        client.find_semantic("submit button", role="button", viewport_only=True)
        client.extract(selector="table", mode="table")
        client.upload("e3", "/tmp/doc.pdf")
        client.console(level="error")
        client.network(status_filter="errors", include_body=True)
        client.cookies.get(domain="example.com")
        client.storage.set("k", "v", storage_type="sessionStorage")
        client.storage.get(storage_type="localStorage")
        client.wait(mode="timeout", duration_ms=250, timeout_ms=3000)
        client.windows.list()
        client.downloads.list(limit=5)
        client.session.export()
        client.close()

        with tempfile.TemporaryDirectory() as td:
            pdf_file = os.path.join(td, "out.pdf")
            pdf_bytes = client.pdf(file=pdf_file)
            self.assertEqual(pdf_bytes, b"%PDF-1.4")
            with open(pdf_file, "rb") as f:
                self.assertEqual(f.read(), b"%PDF-1.4")

            err_shot = os.path.join(td, "err.png")
            with self.assertRaises(RuntimeError):
                client.screenshot(file=err_shot, element_id="err")
            self.assertFalse(os.path.exists(err_shot))

        with self.assertRaises(RuntimeError):
            client._request("GET", "/fail")

        self.assertEqual(_MockHandler.seen[0]["auth"], "Bearer py-tok")
        self.assertEqual(_MockHandler.seen[1]["body"]["url"], "https://example.com")
        self.assertTrue(_MockHandler.seen[2]["body"]["native"])
        self.assertEqual(_MockHandler.seen[3]["path"], "/wait")
        self.assertEqual(_MockHandler.seen[4]["body"]["action"], "selectOption")
        self.assertEqual(_MockHandler.seen[4]["body"]["optionValue"], "v1")
        self.assertIn("mode=json", _MockHandler.seen[5]["path"])
        self.assertIn("viewportOnly=true", _MockHandler.seen[5]["path"])
        self.assertIn("coords=true", _MockHandler.seen[5]["path"])
        self.assertIn("/find/semantic", _MockHandler.seen[6]["path"])
        self.assertEqual(_MockHandler.seen[7]["path"], "/extract?mode=table&selector=table")
        self.assertEqual(_MockHandler.seen[8]["body"], {"target": "e3", "paths": ["/tmp/doc.pdf"]})
        self.assertEqual(_MockHandler.seen[13]["path"], "/storage?type=local")
        self.assertEqual(_MockHandler.seen[14]["body"], {"mode": "timeout", "timeoutMs": 3000, "durationMs": 250})
        self.assertEqual(_MockHandler.seen[15]["path"], "/windows")
        self.assertEqual(_MockHandler.seen[18]["path"], "/tabs/close")


if __name__ == "__main__":
    unittest.main()
