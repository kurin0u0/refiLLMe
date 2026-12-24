# Codex lab

End-to-end tests. A real `codex` runs into a made-up usage limit, and refiLLMe has to get the conversation going again, exactly once. No account is needed and nothing leaves the machine.

```bash
npm install --prefix /tmp/codex @openai/codex@latest
swift build --product refillctl
python3 tools/codex-lab/scenarios.py \
  --codex /tmp/codex/node_modules/.bin/codex \
  --refillctl .build/debug/refillctl
```

Add names such as `X1 X4` at the end to run only those. All of them take about two minutes, because Codex looks at its queue every ten seconds.

| File | What it does |
| --- | --- |
| `backend.py` | Plays the model and the quota service: answers, runs out, recovers |
| `lab.py` | A Codex folder of its own, a stand-in for the desktop app, and `refillctl run` |
| `scenarios.py` | The tests. X1 to X8 are listed in the [test plan](../../docs/codex-auto-continue/tdd-opus.md) |
| `on_mac.py` | The same with the packaged app, on a Mac of GitHub Actions only |

GitHub Actions installs the newest Codex each time, so a failure without a change here means that Codex has changed.
