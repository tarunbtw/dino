import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

from dino_browser import Dino


class _MockHandler(BaseHTTPRequestHandler):
    seen = []

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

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
        if self.path == "/fail":
            self.send_response(401)
            self.end_headers()
            self.wfile.write(b'{"error":"Unauthorized"}')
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

    def test_client_requests_and_error_handling(self):
        _MockHandler.seen.clear()
        client = Dino(host="127.0.0.1", port=self.port, socket_path="/nonexistent/sock", token="py-tok")
        self.assertEqual(client.status()["result"], "ok")
        client.goto("https://example.com")
        client.click("e1", native=True)
        client.snapshot(mode="json", viewport_only=True, limit=10)

        with self.assertRaises(RuntimeError):
            client._request("GET", "/fail")

        self.assertEqual(_MockHandler.seen[0]["auth"], "Bearer py-tok")
        self.assertEqual(_MockHandler.seen[1]["body"]["url"], "https://example.com")
        self.assertTrue(_MockHandler.seen[2]["body"]["native"])
        self.assertIn("mode=json", _MockHandler.seen[3]["path"])
        self.assertIn("viewportOnly=true", _MockHandler.seen[3]["path"])


if __name__ == "__main__":
    unittest.main()
