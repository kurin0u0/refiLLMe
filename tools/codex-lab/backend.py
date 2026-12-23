"""A made-up model and quota service for a real Codex to talk to.

It answers just enough for Codex to run turns, start subtasks, run into its usage limit and ask how much is left.
Nothing here leaves the machine, and no account is needed.
"""

import json
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FIVE_HOURS = 5 * 3600
WEEK = 7 * 86400


class Server(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        """Codex hanging up in the middle is part of the tests, and nothing to report."""


class Backend:
    """The quota is used up until `opens_at`. `says_until` is the reset time it tells, which can be too early."""

    def __init__(self):
        self.opens_at = 0.0
        self.says_until = 0.0
        self.weekly = False
        # Requests that still go through before the quota is used up. None: does not count.
        self.requests_left = None
        # Only requests of subtasks run into the limit, after a pause that lets the main conversation finish.
        self.only_subtasks = False
        self.lock = threading.Lock()
        backend = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *_):
                pass

            def do_GET(self):
                if "usage" in self.path:
                    self.reply(200, backend.usage())
                else:
                    self.reply(404, {"error": {"message": "not made up"}})

            def do_POST(self):
                request = self.read()
                if not self.path.rstrip("/").endswith("/responses"):
                    self.reply(404, {"error": {"message": "not made up"}})
                elif backend.refuses(request):
                    self.reply(429, {"error": {
                        "type": "usage_limit_reached", "message": "The usage limit has been reached",
                        "plan_type": "plus", "resets_at": int(backend.says_until),
                    }}, backend.headers())
                else:
                    self.stream(backend.answer(request))

            def read(self):
                if self.headers.get("transfer-encoding", "").lower() == "chunked":
                    body = b""
                    while size := int(self.rfile.readline().strip() or b"0", 16):
                        body += self.rfile.read(size)
                        self.rfile.readline()
                    self.rfile.readline()
                else:
                    body = self.rfile.read(int(self.headers.get("content-length") or 0))
                try:
                    return json.loads(body)
                except ValueError:
                    return {}

            def reply(self, status, value, headers=()):
                self.send(status, "application/json", json.dumps(value).encode(), headers)

            def stream(self, events):
                body = "".join(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n" for event in events)
                self.send(200, "text/event-stream", body.encode(), backend.headers())

            def send(self, status, kind, body, headers):
                self.send_response(status)
                self.send_header("content-type", kind)
                self.send_header("content-length", str(len(body)))
                for name, value in headers:
                    self.send_header(name, value)
                self.end_headers()
                self.wfile.write(body)

        self.server = Server(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()

    # What the test decides

    def use_up(self, seconds, says=None, weekly=False):
        """Nothing goes through for so many seconds. `says` is the wait it tells, if that is something else."""
        now = time.time()
        self.opens_at = now + seconds
        self.says_until = now + (says if says is not None else seconds)
        self.weekly = weekly

    def give_back(self):
        self.opens_at = 0.0

    # What Codex sees

    @property
    def is_used_up(self):
        return time.time() < self.opens_at

    def windows(self):
        now = time.time()
        # A time that turns out too early is corrected once it has passed.
        until = self.says_until if self.says_until > now else self.opens_at
        full = self.is_used_up
        five_hours = (100, until) if full and not self.weekly else (3, now + FIVE_HOURS)
        week = (100, until) if full and self.weekly else (20, now + WEEK)
        return five_hours, week

    def usage(self):
        five_hours, week = self.windows()

        def window(figures, length):
            used, until = figures
            return {"used_percent": used, "limit_window_seconds": length,
                    "reset_after_seconds": int(until - time.time()), "reset_at": int(until)}

        return {
            "user_id": "user-made-up", "account_id": "account-made-up", "email": "nobody@example.com", "plan_type": "plus",
            "rate_limit": {"allowed": not self.is_used_up, "limit_reached": self.is_used_up,
                           "primary_window": window(five_hours, FIVE_HOURS), "secondary_window": window(week, WEEK)},
            "credits": {"has_credits": False, "unlimited": False, "balance": "0"},
        }

    def headers(self):
        five_hours, week = self.windows()
        return [
            ("x-codex-primary-used-percent", str(five_hours[0])), ("x-codex-primary-window-minutes", str(FIVE_HOURS // 60)),
            ("x-codex-primary-reset-at", str(int(five_hours[1]))),
            ("x-codex-secondary-used-percent", str(week[0])), ("x-codex-secondary-window-minutes", str(WEEK // 60)),
            ("x-codex-secondary-reset-at", str(int(week[1]))),
        ]

    def refuses(self, request):
        if self.only_subtasks:
            if "SUBTASK" not in " ".join(self.said(request)) or not self.is_used_up:
                return False
            time.sleep(3)
            return True
        with self.lock:
            if self.requests_left is not None and self.is_used_up:
                self.requests_left -= 1
                return self.requests_left < 0
        return self.is_used_up

    @staticmethod
    def said(request):
        return [part.get("text") or "" for item in request.get("input", []) if item.get("role") == "user"
                for part in item.get("content") or [] if isinstance(part, dict)]

    def answer(self, request):
        said = self.said(request)
        if said and said[-1].startswith("SLOWLY"):
            time.sleep(8)
        kinds = [item.get("type") for item in request.get("input", [])]
        name = uuid.uuid4().hex[:12]
        if said and said[-1].startswith("SPAWN TWO") and "function_call_output" not in kinds:
            items = [self.spawn(request, name, number) for number in range(2)]
        else:
            items = [{"type": "message", "role": "assistant", "id": f"msg_{name}",
                      "content": [{"type": "output_text", "text": "made up: done"}]}]
        usage = {"input_tokens": 10, "input_tokens_details": None, "output_tokens": 5, "output_tokens_details": None, "total_tokens": 15}
        return [
            {"type": "response.created", "response": {"id": name}},
            *({"type": "response.output_item.done", "output_index": index, "item": item} for index, item in enumerate(items)),
            {"type": "response.completed", "response": {"id": name, "usage": usage}},
        ]

    @staticmethod
    def spawn(request, name, number):
        call = {"type": "function_call", "id": f"fc_{number}_{name}", "call_id": f"call_{number}_{name}", "name": "spawn_agent",
                "arguments": json.dumps({"message": f"SUBTASK {number}: reply ok", "task_name": f"subtask_{number}"})}
        # Some versions keep the tool in a group.
        for tool in request.get("tools", []):
            if any(member.get("name") == "spawn_agent" for member in tool.get("tools") or []):
                call["namespace"] = tool.get("name")
        return call
