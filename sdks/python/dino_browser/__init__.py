"""
Dino Browser Python SDK
High-speed native macOS agentic browser driver, token-optimized perception, and Unix domain socket bridge.
"""

import http.client
import json
import os
import shutil
import socket
import subprocess
import sys
import urllib.parse
from typing import Optional, Dict, Any, List, Union

__version__ = "0.70.0"


class UnixHTTPConnection(http.client.HTTPConnection):
    """HTTPConnection over a local Unix domain socket."""

    def __init__(self, socket_path: str, timeout: float = 30.0):
        super().__init__("localhost", timeout=timeout)
        self.socket_path = socket_path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.socket_path)


class PlaybookNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def record(self, name: str) -> Dict[str, Any]:
        return self._client._request("POST", "/playbook/record", {"name": name})

    def stop(self) -> Dict[str, Any]:
        return self._client._request("POST", "/playbook/stop")

    def run(self, name: str, variables: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
        return self._client._request("POST", "/playbook/replay", {"name": name, "variables": variables or {}})

    def list(self) -> Dict[str, Any]:
        return self._client._request("GET", "/playbook/list")

    def export(self, name: str) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"name": name})
        return self._client._request("GET", f"/playbook/export?{qs}")

    def delete(self, name: str) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"name": name})
        return self._client._request("DELETE", f"/playbook?{qs}")


class RouteNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def block(self, pattern: str) -> Dict[str, Any]:
        return self._client._request("POST", "/route", {"pattern": pattern, "action": "abort"})

    def mock(self, pattern: str, body: Any, status: int = 200, headers: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
        return self._client._request("POST", "/route", {
            "pattern": pattern,
            "action": "mock",
            "body": body,
            "status": status,
            "headers": headers
        })

    def list(self) -> Dict[str, Any]:
        return self._client._request("GET", "/route/list")

    def clear(self) -> Dict[str, Any]:
        return self._client._request("DELETE", "/route")


class HITLNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def status(self) -> Dict[str, Any]:
        return self._client._request("GET", "/hitl/status")

    def resolve(self) -> Dict[str, Any]:
        return self._client._request("POST", "/hitl/resolve")


class CookiesNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def get(self, domain: Optional[str] = None, all_domains: bool = False, tab_id: Optional[str] = None) -> Dict[str, Any]:
        params: Dict[str, str] = {}
        if domain:
            params["domain"] = domain
        if all_domains:
            params["allDomains"] = "true"
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._client._request("GET", f"/cookies?{qs}" if qs else "/cookies")

    def set(
        self,
        cookies: Union[Dict[str, Any], List[Dict[str, Any]]],
        domain: Optional[str] = None,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        if isinstance(cookies, list):
            body: Dict[str, Any] = {"cookies": cookies}
            if domain:
                body["domain"] = domain
        else:
            body = dict(cookies)
            if domain and "domain" not in body:
                body["domain"] = domain
        if tab_id:
            body["tabId"] = tab_id
        return self._client._request("POST", "/cookies", body)

    def clear(self, domain: Optional[str] = None, all_domains: bool = False, tab_id: Optional[str] = None) -> Dict[str, Any]:
        body: Dict[str, Any] = {"allDomains": all_domains}
        if domain:
            body["domain"] = domain
        if tab_id:
            body["tabId"] = tab_id
        return self._client._request("DELETE", "/cookies", body)


class StorageNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def get(self, storage_type: str = "all", redact: bool = True, tab_id: Optional[str] = None) -> Dict[str, Any]:
        mapped = {"localStorage": "local", "sessionStorage": "session"}.get(storage_type, storage_type)
        params: Dict[str, str] = {"type": mapped}
        if not redact:
            params["redact"] = "false"
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._client._request("GET", f"/storage?{qs}")

    def set(
        self,
        key: str,
        value: str,
        storage_type: str = "localStorage",
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        body: Dict[str, Any] = {"key": key, "value": value, "type": storage_type}
        if tab_id:
            body["tabId"] = tab_id
        return self._client._request("POST", "/storage", body)

    def clear(self, storage_type: str = "all", key: Optional[str] = None, tab_id: Optional[str] = None) -> Dict[str, Any]:
        body: Dict[str, Any] = {"type": storage_type}
        if key:
            body["key"] = key
        if tab_id:
            body["tabId"] = tab_id
        return self._client._request("DELETE", "/storage", body)


class DownloadsNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def list(self, limit: int = 20) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"limit": str(limit)})
        return self._client._request("GET", f"/downloads?{qs}")

    def last(self) -> Dict[str, Any]:
        return self._client._request("GET", "/downloads/last")

    def wait(
        self,
        timeout_ms: int = 15000,
        filename: Optional[str] = None,
        since: Optional[Union[str, float]] = None
    ) -> Dict[str, Any]:
        body: Dict[str, Any] = {"timeoutMs": timeout_ms}
        if filename:
            body["filename"] = filename
        if since is not None:
            body["since"] = since
        return self._client._request("POST", "/downloads/wait", body)

    def delete(self, filename: str) -> Dict[str, Any]:
        return self._client._request("DELETE", "/downloads", {"filename": filename})


class WindowsNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def list(self) -> Dict[str, Any]:
        return self._client._request("GET", "/windows")

    def create(self, url: Optional[str] = None) -> Dict[str, Any]:
        body: Dict[str, Any] = {}
        if url:
            body["url"] = url
        return self._client._request("POST", "/windows/new", body)

    def focus(self, window_id: str) -> Dict[str, Any]:
        return self._client._request("POST", "/windows/focus", {"windowId": window_id})

    def close(self, window_id: Optional[str] = None) -> Dict[str, Any]:
        body: Dict[str, Any] = {"windowId": window_id} if window_id else {}
        return self._client._request("POST", "/windows/close", body)


class DialogNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def get(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"tabId": tab_id}) if tab_id else ""
        return self._client._request("GET", f"/dialog?{qs}" if qs else "/dialog")

    def handle(self, policy: Optional[str] = None, action: Optional[str] = None, response: Optional[str] = None, tab_id: Optional[str] = None) -> Dict[str, Any]:
        body: Dict[str, Any] = {}
        if policy:
            body["policy"] = policy
        if action:
            body["action"] = action
        if response is not None:
            body["response"] = response
        if tab_id:
            body["tabId"] = tab_id
        return self._client._request("POST", "/dialog", body)


class SessionNamespace:
    def __init__(self, client: "Dino"):
        self._client = client

    def export(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"tabId": tab_id}) if tab_id else ""
        return self._client._request("GET", f"/session/export?{qs}" if qs else "/session/export")

    def import_state(self, state: Dict[str, Any], tab_id: Optional[str] = None) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"tabId": tab_id}) if tab_id else ""
        return self._client._request("POST", f"/session/import?{qs}" if qs else "/session/import", state)


class Dino:
    """
    Client for interacting with Dino's native Apple Silicon browser engine and Unix socket daemon.
    """

    def __init__(
        self,
        port: Optional[int] = None,
        host: str = "127.0.0.1",
        socket_path: Optional[str] = None,
        token: Optional[str] = None
    ):
        if sys.platform != "darwin":
            sys.stderr.write("Dino is a native Apple Silicon browser engine and runs on macOS.\n")

        self.port = port if port is not None else 9222
        self.host = host
        if socket_path is not None:
            self.socket_path = socket_path or None
        elif port is not None or host != "127.0.0.1":
            self.socket_path = None
        else:
            self.socket_path = self._resolve_socket_path()
        self.token = token if token is not None else self._load_token()

        self.playbook = PlaybookNamespace(self)
        self.route = RouteNamespace(self)
        self.hitl = HITLNamespace(self)
        self.cookies = CookiesNamespace(self)
        self.storage = StorageNamespace(self)
        self.downloads = DownloadsNamespace(self)
        self.session = SessionNamespace(self)
        self.windows = WindowsNamespace(self)
        self.dialog = DialogNamespace(self)

    @staticmethod
    def _load_token() -> str:
        env = os.environ.get("DINO_TOKEN")
        if env:
            return env.strip()
        token_path = os.path.expanduser("~/.dino/agent-token")
        if os.path.exists(token_path):
            try:
                with open(token_path, "r", encoding="utf-8") as f:
                    return f.read().strip()
            except Exception:
                pass
        return ""

    @staticmethod
    def _is_process_alive(pid: Any) -> bool:
        if not isinstance(pid, int) or pid <= 0:
            return False
        try:
            os.kill(pid, 0)
            return True
        except PermissionError:
            return True
        except OSError:
            return False

    @classmethod
    def _resolve_socket_path(cls, profile: Optional[str] = None) -> Optional[str]:
        workers_dir = os.path.expanduser("~/.dino/workers")
        if os.path.exists(workers_dir):
            try:
                for entry in os.listdir(workers_dir):
                    if entry.startswith("worker-") and entry.endswith(".json"):
                        try:
                            with open(os.path.join(workers_dir, entry), "r", encoding="utf-8") as f:
                                data = json.load(f)
                            if not cls._is_process_alive(data.get("pid")):
                                continue
                            sock_path = data.get("socketPath")
                            if isinstance(sock_path, str) and os.path.exists(sock_path):
                                if not profile or data.get("profile") == profile:
                                    return sock_path
                        except Exception:
                            pass
            except Exception:
                pass

        if profile:
            return None

        sock = os.path.expanduser("~/.dino/dino.sock")
        if os.path.exists(sock):
            return sock

        if os.path.exists(workers_dir):
            try:
                for entry in os.listdir(workers_dir):
                    if entry.endswith(".sock"):
                        return os.path.join(workers_dir, entry)
            except Exception:
                pass
        return None

    @staticmethod
    def _resolve_binary() -> Optional[str]:
        env_bin = os.environ.get("DINO_BIN")
        if env_bin and os.path.exists(env_bin):
            return env_bin
        for app_bin in (
            "/Applications/Dino.app/Contents/MacOS/Dino",
            "/Applications/Dino.app/Contents/MacOS/dino",
            os.path.expanduser("~/.dino/bin/dino"),
        ):
            if os.path.exists(app_bin):
                return app_bin
        return shutil.which("dino")

    @classmethod
    def start_worker(cls, profile: str = "agent", idle_timeout: int = 60, port: Optional[int] = None) -> "Dino":
        """Spins up a headless Dino worker process and returns a connected client."""
        binary = cls._resolve_binary() or "dino"
        cmd = [binary, "start", "--profile", profile, "--idle-timeout", str(idle_timeout)]
        if port:
            cmd.extend(["--port", str(port)])
        res = subprocess.run(cmd, capture_output=True, text=True, check=True)
        parsed_port: Optional[int] = port
        parsed_socket: Optional[str] = None
        for line in res.stdout.splitlines():
            stripped = line.strip()
            if "Socket:" in stripped:
                candidate = stripped.split("Socket:", 1)[1].strip()
                if candidate:
                    parsed_socket = candidate
            elif "HTTP: http://127.0.0.1:" in stripped:
                try:
                    parsed_port = int(stripped.split(":")[-1].strip())
                except ValueError:
                    pass
        if parsed_socket:
            return cls(port=parsed_port or 9222, socket_path=parsed_socket)
        return cls(port=parsed_port or 9222)

    launch = start_worker

    def _get_connection(self, timeout: float = 30.0) -> http.client.HTTPConnection:
        if self.socket_path and os.path.exists(self.socket_path):
            return UnixHTTPConnection(self.socket_path, timeout=timeout)
        return http.client.HTTPConnection(self.host, self.port, timeout=timeout)

    def _request(self, method: str, endpoint: str, body: Optional[Any] = None, timeout: float = 30.0) -> Any:
        headers = {
            "Content-Type": "application/json"
        }
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"

        payload = json.dumps(body).encode("utf-8") if body is not None else None
        if payload is not None:
            headers["Content-Length"] = str(len(payload))

        conn = self._get_connection(timeout=timeout)
        try:
            conn.request(method, endpoint, body=payload, headers=headers)
            resp = conn.getresponse()
            raw = resp.read().decode("utf-8")
            if resp.status >= 400:
                raise RuntimeError(f"Dino HTTP {resp.status}: {raw}")
            if not raw:
                return None
            try:
                return json.loads(raw)
            except Exception:
                return raw
        finally:
            conn.close()

    def _request_bytes(self, endpoint: str, file: Optional[str] = None, timeout: float = 30.0) -> bytes:
        headers = {}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"

        conn = self._get_connection(timeout=timeout)
        try:
            conn.request("GET", endpoint, headers=headers)
            resp = conn.getresponse()
            data = resp.read()
            if resp.status >= 400:
                raise RuntimeError(f"Dino HTTP {resp.status}: {data.decode('utf-8', errors='ignore')}")
            if file:
                with open(file, "wb") as f:
                    f.write(data)
            return data
        finally:
            conn.close()

    def _run_action(
        self,
        body: Dict[str, Any],
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        res = self._request("POST", "/action", body)
        if wait:
            if isinstance(wait, dict):
                wait_opts = dict(wait)
                if tab_id and "tab_id" not in wait_opts:
                    wait_opts["tab_id"] = tab_id
                self.wait(**wait_opts)
            else:
                self.wait(mode="auto", tab_id=tab_id)
        return res

    # --- Status & Tabs ---

    def status(self) -> Dict[str, Any]:
        """Returns browser and worker status."""
        return self._request("GET", "/status")

    def cdp_version(self) -> Dict[str, Any]:
        """Returns Chrome DevTools Protocol version declaration."""
        return self._request("GET", "/json/version")

    def tabs(self) -> List[Dict[str, Any]]:
        """Lists active tabs."""
        res = self._request("GET", "/tabs")
        return res.get("tabs", []) if isinstance(res, dict) else []

    def new_tab(self, url: str = "", is_ghost: bool = False, select: bool = True) -> Dict[str, Any]:
        """Creates a new browser tab."""
        return self._request("POST", "/tabs/new", {"url": url, "isGhost": is_ghost, "select": select})

    def switch_tab(self, tab_id_or_index: Union[str, int]) -> Dict[str, Any]:
        """Switches the active tab by ID or index."""
        body: Dict[str, Any] = {"index": tab_id_or_index} if isinstance(tab_id_or_index, int) else {"tabId": tab_id_or_index}
        return self._request("POST", "/tabs/switch", body)

    def close_tab(self, tab_id_or_index: Optional[Union[str, int]] = None) -> Dict[str, Any]:
        """Closes a tab by ID or index, or closes the active tab."""
        if isinstance(tab_id_or_index, int):
            body: Dict[str, Any] = {"index": tab_id_or_index}
        elif tab_id_or_index:
            body = {"tabId": tab_id_or_index}
        else:
            body = {}
        return self._request("POST", "/tabs/close", body)

    def close(self, tab_id_or_index: Optional[Union[str, int]] = None) -> Dict[str, Any]:
        """Alias for close_tab()."""
        return self.close_tab(tab_id_or_index)

    # --- Navigation ---

    def goto(self, url: str, allow_local_files: bool = False, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Navigates active tab to a URL."""
        return self._request("POST", "/navigate", {
            "action": "url",
            "url": url,
            "allowLocalFiles": allow_local_files,
            "tabId": tab_id
        })

    def navigate(self, url: str, allow_local_files: bool = False, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Alias for goto()."""
        return self.goto(url, allow_local_files=allow_local_files, tab_id=tab_id)

    def back(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Navigates back."""
        return self._request("POST", "/navigate", {"action": "back", "tabId": tab_id})

    def forward(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Navigates forward."""
        return self._request("POST", "/navigate", {"action": "forward", "tabId": tab_id})

    def reload(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Reloads active tab."""
        return self._request("POST", "/navigate", {"action": "reload", "tabId": tab_id})

    # --- Perception & Inspection ---

    def snapshot(
        self,
        mode: str = "text",
        limit: Optional[int] = None,
        offset: Optional[int] = None,
        viewport_only: bool = False,
        coords: bool = False,
        include_coords: bool = False,
        target: Optional[str] = None,
        role: Optional[str] = None,
        text: Optional[str] = None,
        depth: Optional[int] = None,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Captures a token-optimized semantic tree snapshot."""
        params: Dict[str, str] = {"mode": mode}
        if limit is not None:
            params["limit"] = str(limit)
        if offset is not None:
            params["offset"] = str(offset)
        if viewport_only:
            params["viewportOnly"] = "true"
        if coords or include_coords:
            params["coords"] = "true"
        if target:
            params["target"] = target
        if role:
            params["role"] = role
        if text:
            params["text"] = text
        if depth is not None:
            params["depth"] = str(depth)
        if tab_id:
            params["tabId"] = tab_id

        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/snapshot?{qs}")

    def diff(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        """Returns minimal differential DOM changes since last snapshot/diff."""
        endpoint = f"/diff?tabId={urllib.parse.quote(tab_id)}" if tab_id else "/diff"
        return self._request("GET", endpoint)

    def find(
        self,
        role: Optional[str] = None,
        text: Optional[str] = None,
        selector: Optional[str] = None,
        viewport_only: bool = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Searches for elements matching criteria without full tree cost."""
        params: Dict[str, str] = {}
        if role:
            params["role"] = role
        if text:
            params["text"] = text
        if selector:
            params["selector"] = selector
        if viewport_only:
            params["viewportOnly"] = "true"
        if tab_id:
            params["tabId"] = tab_id

        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/find?{qs}")

    def find_semantic(
        self,
        query: str,
        role: Optional[str] = None,
        viewport_only: bool = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Searches for elements matching a natural-language semantic query."""
        params: Dict[str, str] = {"query": query}
        if role:
            params["role"] = role
        if viewport_only:
            params["viewportOnly"] = "true"
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/find/semantic?{qs}")

    def extract(
        self,
        selector: Optional[str] = None,
        mode: str = "auto",
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Extracts structured data (table, jsonld, records, or auto) from the page."""
        params: Dict[str, str] = {"mode": mode}
        if selector:
            params["selector"] = selector
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/extract?{qs}")

    # --- Atomic Actions ---

    def click(
        self,
        target: str,
        native: bool = False,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Clicks an element by ref (e.g. 'e1') or selector."""
        return self._run_action({
            "action": "click",
            "target": target,
            "native": native,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def dblclick(
        self,
        target: str,
        native: bool = False,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Double clicks an element."""
        return self._run_action({
            "action": "dblclick",
            "target": target,
            "native": native,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def type(
        self,
        target: str,
        text: str,
        submit: bool = False,
        clear: bool = False,
        native: bool = False,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Types text into an element."""
        return self._run_action({
            "action": "type",
            "target": target,
            "text": text,
            "submit": submit,
            "clear": clear,
            "native": native,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def press(
        self,
        key: str,
        modifiers: Optional[List[str]] = None,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Presses a key (e.g. 'Enter', 'Escape', 'Tab')."""
        return self._run_action({
            "action": "press",
            "key": key,
            "modifiers": modifiers or [],
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def select(
        self,
        target: str,
        value: Optional[str] = None,
        text: Optional[str] = None,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Selects an option inside a <select> dropdown by value or visible text."""
        return self._run_action({
            "action": "selectOption",
            "target": target,
            "optionValue": value,
            "optionText": text,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def scroll(
        self,
        direction: str = "down",
        amount: int = 300,
        native: bool = False,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Scrolls the page or element."""
        return self._run_action({
            "action": "scroll",
            "direction": direction,
            "amount": amount,
            "native": native,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def drag(
        self,
        from_target: str,
        to_target: str,
        native: bool = True,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Drags from one element to another."""
        return self._run_action({
            "action": "drag",
            "target": from_target,
            "toTarget": to_target,
            "native": native,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def hover(
        self,
        target: str,
        wait: Union[bool, Dict[str, Any]] = False,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Hovers over an element."""
        return self._run_action({
            "action": "hover",
            "target": target,
            "tabId": tab_id
        }, wait=wait, tab_id=tab_id)

    def upload(
        self,
        target: str,
        files: Union[str, List[str]],
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Stages and uploads one or more local files into a file input element."""
        paths = [files] if isinstance(files, str) else list(files)
        body: Dict[str, Any] = {
            "target": target,
            "paths": paths
        }
        if tab_id:
            body["tabId"] = tab_id
        return self._request("POST", "/upload", body)

    def wait(
        self,
        mode: str = "auto",
        selector: Optional[str] = None,
        timeout: Optional[int] = None,
        timeout_ms: Optional[int] = None,
        duration: Optional[float] = None,
        duration_ms: Optional[int] = None,
        url_pattern: Optional[str] = None,
        state: Optional[str] = None,
        quiet_ms: Optional[int] = None,
        idle_ms: Optional[int] = None,
        text: Optional[str] = None,
        tab_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """Waits for page conditions: auto stability, selector, networkidle, url, state, or duration."""
        body: Dict[str, Any] = {"mode": mode}
        if selector:
            body["selector"] = selector
        resolved_timeout = timeout_ms if timeout_ms is not None else timeout
        resolved_duration = duration_ms if duration_ms is not None else (int(duration) if duration is not None else None)
        if resolved_timeout is not None:
            body["timeoutMs"] = resolved_timeout
        if resolved_duration is not None:
            body["durationMs"] = resolved_duration
        if url_pattern:
            body["urlPattern"] = url_pattern
        if state:
            body["state"] = state
        if quiet_ms is not None:
            body["quietMs"] = quiet_ms
        if idle_ms is not None:
            body["idleMs"] = idle_ms
        if text:
            body["text"] = text
        if tab_id:
            body["tabId"] = tab_id
        return self._request("POST", "/wait", body)

    def evaluate(self, expression: str, world: str = "isolated", tab_id: Optional[str] = None) -> Any:
        """Evaluates JavaScript expression in isolated or page world."""
        res = self._request("POST", "/evaluate", {
            "expression": expression,
            "world": world,
            "tabId": tab_id
        })
        return res.get("result") if isinstance(res, dict) else res

    # --- Vision, Screenshot & PDF ---

    def screenshot(
        self,
        file: Optional[str] = None,
        labeled: bool = False,
        crop: bool = False,
        full_page: bool = False,
        clip: Optional[Dict[str, int]] = None,
        element_id: Optional[str] = None,
        tab_id: Optional[str] = None
    ) -> bytes:
        """
        Captures a high-resolution screenshot.
        Set crop=True with labeled=True to crop image to the active interaction region (Set-of-Marks).
        """
        params: Dict[str, str] = {}
        if labeled:
            params["labeled"] = "true"
        if crop:
            params["somCrop"] = "true"
        if full_page:
            params["fullPage"] = "true"
        if element_id:
            params["elementId"] = element_id
        if clip:
            params["clip"] = f"{clip['x']},{clip['y']},{clip['width']},{clip['height']}"
        if tab_id:
            params["tabId"] = tab_id

        qs = urllib.parse.urlencode(params)
        endpoint = f"/screenshot?{qs}" if qs else "/screenshot"
        return self._request_bytes(endpoint, file=file)

    def pdf(
        self,
        file: Optional[str] = None,
        clip: Optional[Dict[str, int]] = None,
        tab_id: Optional[str] = None
    ) -> bytes:
        """Exports the active tab to a vector PDF document."""
        params: Dict[str, str] = {}
        if clip:
            params["clip"] = f"{clip['x']},{clip['y']},{clip['width']},{clip['height']}"
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._request_bytes(f"/pdf?{qs}" if qs else "/pdf", file=file)

    # --- Telemetry ---

    def console(self, level: Optional[str] = None, tab_id: Optional[str] = None) -> Dict[str, Any]:
        params: Dict[str, str] = {}
        if level:
            params["level"] = level
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/console?{qs}" if qs else "/console")

    def clear_console(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"tabId": tab_id}) if tab_id else ""
        return self._request("DELETE", f"/console?{qs}" if qs else "/console")

    def network(self, status_filter: Optional[str] = None, include_body: bool = False, tab_id: Optional[str] = None) -> Dict[str, Any]:
        params: Dict[str, str] = {}
        if status_filter:
            params["statusFilter"] = status_filter
        if include_body:
            params["includeBody"] = "true"
        if tab_id:
            params["tabId"] = tab_id
        qs = urllib.parse.urlencode(params)
        return self._request("GET", f"/network?{qs}" if qs else "/network")

    def clear_network(self, tab_id: Optional[str] = None) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"tabId": tab_id}) if tab_id else ""
        return self._request("DELETE", f"/network?{qs}" if qs else "/network")


class _LazyDinoProxy:
    def __init__(self):
        self._instance: Optional[Dino] = None

    def _get(self) -> Dino:
        if self._instance is None:
            self._instance = Dino()
        return self._instance

    def __getattr__(self, name: str) -> Any:
        return getattr(self._get(), name)


dino: Dino = _LazyDinoProxy()  # type: ignore[assignment]
__all__ = ["Dino", "dino", "__version__"]
