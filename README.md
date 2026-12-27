# refiLLMe

**Go to sleep. It waits for the refill, then gets back to work.**

<img src="docs/images/hero.svg" width="880" alt="A cup runs dry when the quota is used up, refills after the reset, and the job carries on">

English · [简体中文](README.zh-CN.md)

Your coding agent is halfway through a job when the 5-hour limit runs out. In the Claude Code desktop app you tick [Auto-continue when limits reset](https://code.claude.com/docs/en/whats-new/2026-w33), and it picks the job up again by itself. Codex and Antigravity don't have that, so the job sits there until you come back and type "continue".

refiLLMe is a free, open-source Mac menu bar app that does it for both.

> [!IMPORTANT]
> **There is nothing to download yet.** The Codex half is written and will now be tried out on a Mac in daily use. Antigravity comes after that. To hear about the first build, choose **Watch → Custom → Releases** at the top of this page.

<img src="docs/images/panel.en.webp" width="880" alt="The menu bar panel. On top a small tea house: a red-haired hostess with a teapot, a sleepy GPT with pale green hair and a half-full glass, and a cat. Below, two conversations wait for the reset, a weekly limit has a Continue After Reset button, and two results are listed">

<sub>The panel as the app draws it. The conversations and times are made up, and the characters can be switched off.</sub>

## What it will do

- **Pick up where the job stopped.** It continues in the same conversation, with the same model and permissions.
- **Check before it sends.** At the reset time it makes sure the quota is really back, sends one message, and watches for the agent to start working again.
- **Ask about the risky ones.** Conversations with full access continue only if you allow it. When a weekly limit runs out you just get a reminder, with a button if you want that job continued after the reset.
- **Leave you in charge.** Skip one job, pause everything, or continue right now, all from the menu bar.

## What it won't do

- **Get around limits.** It doesn't buy credits or stretch your quota. It waits, like you would.
- **Touch your login.** It doesn't read tokens or passwords, and it has no server.
- **Take over your keyboard or mouse.** It uses commands and plugin hooks that Codex and Antigravity provide, so it works with the screen locked.

## How it works

| | Codex desktop | Antigravity desktop |
| --- | --- | --- |
| Notice the stop | Reads the session log on your Mac | A small plugin with a [`Stop` hook](https://antigravity.google/docs/hooks) |
| Know the reset time | `resets_at` in the log | "Resets in 2h11m50s" in the error message |
| Continue the same conversation | [`codex queue --thread`](https://learn.chatgpt.com/docs/developer-commands?surface=cli) | The plugin's [sidecar](https://antigravity.google/docs/sidecars/) calls `agentapi send-message` |

**Tested so far:** on December 23, both desktop apps continued a conversation in place on a real Mac, with the same model, without popping up a window, and with the screen locked too. An earlier Python version also recognised 20 real limit stops in Codex logs. Running out of quota for real and waiting for the reset is still untested.

All 12 user stories and their acceptance criteria are in the [PRD](docs/01-requirements/prd-opus.md) (in Chinese).

## Roadmap

- [ ] **Test the uncertain parts.** Both apps can continue a conversation in place. Still open: does Antigravity tell plugins when a limit stops a conversation?
- [ ] **Codex first.** The menu bar app, continuing Codex desktop conversations.
- [ ] **Then Antigravity.** Same panel, same rules.
- [ ] **First release.** A build you can download, with install notes in English and Chinese.

It starts with the two desktop apps on macOS 14 or later, Apple silicon.

## You can help now

Has a limit ever stopped Codex or Antigravity on you? [Fill in this short form](https://github.com/kurin0u0/refiLLMe/issues/new?template=0-limit-report.yml) with the app version and the exact error message. Please take out project names and file paths first.

Want to send code? Start with [CONTRIBUTING](CONTRIBUTING.md).

## About the name

Say it out loud: *refill me*. The quota is your cup, the reset is the refill, and there's an LLM hiding in the middle.

## License

The code is under the [MIT License](LICENSE). The characters come with conditions of their own: the hostess and the cat are by [ZipZipPipe](https://space.bilibili.com/4168597), who asks to be named and does not allow commercial use. The GPT comes from [meow-ai-arena](https://github.com/chen-006/meow-ai-arena) under its MIT License; character design reference: 小叶子XIYZ (Bilibili), art and production: 喵了个猫了个咪了个猫. [More about the pictures](Resources/Characters/LICENSE.md).

refiLLMe is an independent project, not affiliated with or endorsed by OpenAI, Anthropic or Google. Product names, trademarks and logos belong to their owners.
