"""One laboratory: a Codex folder of its own, a made-up backend, a stand-in for the desktop app, and refillctl."""

import base64
import glob
import json
import os
import signal
import subprocess
import tempfile
import threading
import time

from backend import Backend

MARKER = "[refiLLMe]"


class Failure(Exception):
    pass


def until(what, condition, seconds):
    """Waits for something to become true and returns it."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if found := condition():
            return found
        time.sleep(0.1)
    raise Failure(f"no {what} within {seconds} s")


class Desktop:
    """A program that keeps conversations loaded, as the desktop app does. Speaks to `codex app-server`."""

    def __init__(self, lab):
        self.answers = {}
        self.news = []
        self.changed = threading.Condition()
        self.last = 0
        self.process = subprocess.Popen(
            [lab.codex, "app-server"], env=lab.environment, cwd=lab.work,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        threading.Thread(target=self._read, daemon=True).start()
        self.ask("initialize", clientInfo={"name": "Codex Desktop", "title": "Codex Desktop", "version": "0"},
                 capabilities={"experimentalApi": True})
        self._write({"method": "initialized"})

    def _write(self, message):
        self.process.stdin.write(json.dumps(message).encode() + b"\n")
        self.process.stdin.flush()

    def _read(self):
        for line in self.process.stdout:
            try:
                message = json.loads(line)
            except ValueError:
                continue
            with self.changed:
                if "id" in message and "method" not in message:
                    self.answers[message["id"]] = message
                else:
                    self.news.append(message)
                self.changed.notify_all()

    def ask(self, method, **parameters):
        self.last += 1
        number = self.last
        message = {"id": number, "method": method}
        if method != "rollout/compress":
            message["params"] = parameters
        self._write(message)
        with self.changed:
            if not self.changed.wait_for(lambda: number in self.answers, 30):
                raise Failure(f"no answer to {method}")
        answer = self.answers[number]
        if "error" in answer:
            raise Failure(f"{method}: {answer['error']}")
        return answer["result"]

    def start(self, folder, **settings):
        return self.ask("thread/start", cwd=folder, **settings)["thread"]["id"]

    def resume(self, conversation):
        self.ask("thread/resume", threadId=conversation)

    def say(self, conversation, text):
        """Runs one turn as the user and returns how it ended."""
        turn = self.ask("turn/start", threadId=conversation, input=[{"type": "text", "text": text, "text_elements": []}])["turn"]["id"]

        def ended():
            for message in self.news:
                if message.get("method") == "turn/completed" and message["params"]["turn"]["id"] == turn:
                    return message["params"]["turn"]

        with self.changed:
            if not self.changed.wait_for(ended, 40):
                raise Failure("the turn did not end")
        return ended()

    def close(self):
        self.process.kill()
        self.process.wait()


class App:
    """refillctl, running the whole chain without an interface."""

    def __init__(self, lab, codex=None, speed=20):
        self.lines = []
        self.process = subprocess.Popen(
            [lab.refillctl, "run", "--state", lab.state, "--codex", codex or lab.codex, "--open", lab.opener, "--speed", str(speed)],
            env=lab.environment, cwd=lab.work, stdout=subprocess.PIPE, stderr=open(lab.path("refillctl.err"), "ab"))
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            self.lines.append(json.loads(line))

    @property
    def records(self):
        return next((line["records"] for line in reversed(self.lines) if "records" in line), [])

    def record(self, conversation):
        return next((record for record in reversed(self.records) if record["conversation"] == conversation), None)

    def wait_for(self, conversation, seconds=60, **wanted):
        def there():
            record = self.record(conversation)
            return record if record and all(record.get(key) == value for key, value in wanted.items()) else None

        try:
            return until(f"record with {wanted}", there, seconds)
        except Failure as failure:
            raise Failure(f"{failure}, but {self.record(conversation)}") from None

    @property
    def notices(self):
        return [line["notice"] for line in self.lines if "notice" in line]

    def quit(self):
        """Asks it to quit the ordinary way. True when nothing was left behind."""
        self.process.send_signal(signal.SIGTERM)
        self.process.wait(30)
        time.sleep(0.2)
        return next(line["quit"] for line in reversed(self.lines) if "quit" in line)

    def kill(self):
        self.process.kill()
        self.process.wait()


class Lab:
    def __init__(self, codex, refillctl=None, state=None):
        self.codex, self.refillctl = codex, refillctl
        self.folder = tempfile.TemporaryDirectory(prefix="codex-lab-")
        self.home, self.work = self.path("home"), self.path("garden")
        self.state = state or self.path("state")
        for folder in (self.home, self.work, self.state):
            os.makedirs(folder, exist_ok=True)
        self.backend = Backend()
        self.environment = dict(os.environ, CODEX_HOME=self.home, NO_PROXY="127.0.0.1,localhost", no_proxy="127.0.0.1,localhost")
        self.write(os.path.join(self.home, "config.toml"), f'''
model = "gpt-5.1-codex"
model_provider = "made-up"
approval_policy = "on-request"
sandbox_mode = "read-only"
check_for_update_on_startup = false
chatgpt_base_url = "{self.backend.url}/backend-api/"

[model_providers.made-up]
name = "made up"
base_url = "{self.backend.url}/v1"
wire_api = "responses"
requires_openai_auth = false
request_max_retries = 0
stream_max_retries = 0

[analytics]
enabled = false
''')
        self.write(os.path.join(self.home, "auth.json"), json.dumps(self.login()))
        self.write(os.path.join(self.state, "settings.json"), json.dumps({"version": 1, "setUpAt": "2020-01-01T00:00:00Z"}))
        self.opened = self.path("opened")
        self.opener = self.script("opener", f'echo "$1 $2" >> "{self.opened}"')
        self.programs = []

    def __enter__(self):
        return self

    def __exit__(self, *_):
        for program in self.programs:
            if program.process.poll() is None:
                program.process.kill()
                program.process.wait()
        self.backend.close()
        self.folder.cleanup()

    def path(self, name):
        return os.path.join(self.folder.name, name)

    @staticmethod
    def write(path, text):
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)

    def script(self, name, body):
        path = self.path(name)
        self.write(path, "#!/bin/sh\n" + body + "\n")
        os.chmod(path, 0o755)
        return path

    @staticmethod
    def login():
        """A login that only this backend accepts: it is not signed and names nobody."""
        def part(value):
            return base64.urlsafe_b64encode(json.dumps(value).encode()).rstrip(b"=").decode()

        ticket = ".".join([part({"alg": "none", "typ": "JWT"}), part({
            "email": "nobody@example.com", "exp": int(time.time()) + 86400,
            "https://api.openai.com/auth": {"chatgpt_plan_type": "plus", "chatgpt_account_id": "account-made-up", "chatgpt_user_id": "user-made-up"},
        }), part("none")])
        return {"auth_mode": "chatgpt", "OPENAI_API_KEY": None, "last_refresh": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "tokens": {"id_token": ticket, "access_token": ticket, "refresh_token": "made-up", "account_id": "account-made-up"}}

    def settings(self, **changes):
        path = os.path.join(self.state, "settings.json")
        with open(path, encoding="utf-8") as file:
            settings = json.load(file)
        self.write(path, json.dumps(settings | changes))

    def queue(self, conversation, text):
        """The user queues a message."""
        subprocess.run([self.codex, "queue", "--thread", conversation, "--message", text],
                       env=self.environment, cwd=self.work, capture_output=True, check=True)

    def desktop(self):
        self.programs.append(Desktop(self))
        return self.programs[-1]

    def app(self, **options):
        self.programs.append(App(self, **options))
        return self.programs[-1]

    def refill(self, *arguments):
        """Runs refillctl once and returns what it did."""
        return subprocess.run([self.refillctl, *arguments], env=self.environment, cwd=self.work, capture_output=True, text=True)

    @property
    def links(self):
        """Every link refillctl has opened."""
        if not os.path.exists(self.opened):
            return []
        with open(self.opened, encoding="utf-8") as file:
            return file.read().splitlines()

    def saved(self, conversation):
        """The newest record on disk."""
        with open(os.path.join(self.state, "state.json"), encoding="utf-8") as file:
            return [record for record in json.load(file)["records"] if record["stop"]["conversation"] == conversation][-1]

    def log(self, conversation):
        return next(iter(glob.glob(f"{self.home}/sessions/*/*/*/rollout-*{conversation}.jsonl*")), None)

    def entries(self, conversation, kind):
        with open(self.log(conversation), encoding="utf-8") as file:
            return [entry["payload"] for entry in map(json.loads, file) if entry["type"] == kind]

    def turns(self, conversation):
        """All turns, oldest first, each with what the user side said."""
        with_items = Desktop(self)
        try:
            turns = with_items.ask("thread/turns/list", threadId=conversation, itemsView="full", limit=50)["data"]
        finally:
            with_items.close()
        for turn in turns:
            turn["said"] = [part.get("text", "") for item in turn["items"] if item["type"] == "userMessage" for part in item["content"]]
        return turns[::-1]

    def sent(self, conversation):
        """How many of our messages the conversation got."""
        return sum(text.startswith(MARKER) for turn in self.turns(conversation) for text in turn["said"])
