"""Only local HTTP. Exercise the same session and adapter used by DotChat."""
import json
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

posted = {}
attempts = 0


class Bridge(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, data, code=200):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(data).encode())

    def status(self, rid):
        self.reply(dict(request_id=rid, channel="default", reply_status="pending",
                        delivery_status="failed" if rid == "failed" else "accepted"))

    def do_POST(self):
        assert self.path == "/api/messages"
        assert self.headers["Authorization"] == "Bearer fixture"
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert body["channel"] == "default" and body["idempotency_key"]
        rid = body["text"]
        if rid == "/tutu-profile-sync v1":
            rid = "profile"
        assert rid not in posted
        posted[rid] = body["idempotency_key"]
        self.status(rid)

    def do_GET(self):
        global attempts
        parts = urlsplit(self.path)
        if parts.path == "/health":
            return self.reply({"status": "ok"})
        auth = self.headers["Authorization"]
        if auth == "Bearer invalid":
            return self.reply({}, 401)
        if parts.path == "/api/subscriptions":
            year = 2000 if auth == "Bearer expired" else 2099
            return self.reply({"subscriptions": [dict(id="fixture", channel="default",
                                                       expires_at=f"{year}-01-01T00:00:00Z")]})
        assert auth == "Bearer fixture"
        rid = parts.path.split("/")[3]
        assert rid in posted
        if not parts.path.endswith("/responses"):
            return self.status(rid)
        after = int(parse_qs(parts.query)["after"][0])
        if rid == "recover":
            attempts += 1
            if attempts == 1:
                return self.reply({}, 503)
        if rid == "stop":
            return self.reply({"messages": []})
        kind = "cancel" if rid == "remote" else "progress" if rid == "normal" and not after else "reply"
        text = "recovered" if rid == "recover" else "progress" if kind == "progress" else "final"
        if rid == "profile":
            text = json.dumps(dict(schema="tutu.profile.v1", name="Nova", color="white",
                    appearance=dict(shape="diamond", eyes="dots", eyewear=None, accessories=[],
                                    accessory_colors={}, texture=None)))
        if rid == "normal" and after and len(sys.argv) > 2:
            text = "**Fixture reply** Local messages and profile requests use separate queues."
        self.reply({"responses" if not after else "messages": [
            dict(id=str(after+1), sequence=after+1, kind=kind, request_id=rid,
                 channel="default", text=text, received_at="2026-01-01T00:00:00Z")]})


with ThreadingHTTPServer(("127.0.0.1", 0), Bridge) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}"], check=True, timeout=180)
    if len(sys.argv) > 2:
        assert set(posted) == {"normal", "profile"}
    else:
        assert len(set(posted.values())) == 6 and attempts == 2
    server.shutdown()
