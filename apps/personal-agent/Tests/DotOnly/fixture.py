"""Only local HTTP. Exercise the same session and adapter used by DotChat."""
import json
import tempfile
from pathlib import Path
import subprocess
import sys
import threading
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

posted = {}
restore_posts = []
attempts = 0
reads = Counter()
statuses = Counter()
retry_times = []
replays = []


class Bridge(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, data, code=200, retry=None):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        if retry is not None:
            self.send_header("Retry-After", str(retry))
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
        if rid == "only in memory":
            restore_posts.append(rid)
            rid = "receipt-1"
        if rid == "uncertain":
            replays.append(body["idempotency_key"])
            if len(replays) == 1:
                return self.reply({}, 503)
            assert replays == [replays[0]] * 2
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
            statuses[rid] += 1
            if rid == "quiet" and statuses[rid] == 2:
                return self.reply(dict(request_id=rid, channel="default", reply_status="replied",
                                       delivery_status="accepted", reply="status final"))
            return self.status(rid)
        after = int(parse_qs(parts.query)["after"][0])
        reads[rid] += 1
        if rid == "receipt-1":
            assert after == 0
            if reads[rid] == 2:
                return self.reply({}, 401)
            first = dict(id="p", sequence=8, kind="progress", text="before restart",
                         request_id=rid, channel="default", received_at="2026-01-01T00:00:00Z")
            final = dict(first, id="f", sequence=9, kind="reply", text="after restart")
            return self.reply({"messages": [first] if reads[rid] == 1 else [final, first, final]})
        if rid == "ordered":
            def event(seq, kind, text, request=rid):
                return dict(id=str(seq), sequence=seq, kind=kind, text=text, request_id=request,
                            channel="default", received_at="2026-01-01T00:00:00Z")
            if reads[rid] == 1:
                return self.reply({"messages": [event(1, "progress", "first"), event(2, "reply", "foreign", "other")]})
            assert after == 0
            return self.reply({"responses": [event(3, "progress", "late"), event(2, "reply", "ordered final"),
                                             event(1, "progress", "first"), event(2, "reply", "ordered final")]})
        if rid == "quiet":
            return self.reply({"messages": []})
        if rid == "limited":
            return self.reply({}, 429, 30)
        if rid == "recover":
            retry_times.append(time.monotonic())
            attempts += 1
            if attempts == 1:
                return self.reply({}, 429, 3)
            if attempts == 2:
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
    subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}"], check=True, timeout=300)
    if len(sys.argv) > 2:
        assert set(posted) == {"normal", "profile"}
    else:
        assert len(set(posted.values())) == 10 and attempts == 3
        assert retry_times[1]-retry_times[0] >= 2.9 and retry_times[2]-retry_times[1] >= 3.9
        assert len(replays) == 2 and replays[0] == replays[1]
        assert reads["ordered"] == 2 and reads["limited"] == 1
        assert reads["quiet"] == 3 and statuses["quiet"] == 2 and set(statuses) <= {"stop", "quiet"}
        print("Verified 429/503 delays, replay key, page recovery and idle read counts")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/"receipt.json"
            for phase in ("seed", "recover", "clear"):
                subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}", phase, str(path)],
                               check=True, timeout=60)
                if phase == "seed":
                    record = json.loads(path.read_bytes())
                    assert set(record) == {"binding", "created", "id"} and record["id"] == "receipt-1"
                else:
                    assert not path.exists()
        assert restore_posts == ["only in memory"] and reads["receipt-1"] == 3
        print("Process restart: one POST, explicit replay from zero, retry, clear and isolation passed")
    server.shutdown()
