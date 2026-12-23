# ADR 0001：Swift Package，一个进程

- 状态：定了，2026-12-24
- 节点：`codex-auto-continue`

## 背景

App 要常驻菜单栏，平时几乎不耗电，用户不用另装任何东西。几个 AI 会同时改代码，编译和测试都在 GitHub 的机器上跑。

## 选项

1. Swift Package 加打包脚本，一个进程。
2. Xcode 工程，一个进程。
3. App 加一个独立的后台服务。
4. 沿用 Python 脚本，外面套个壳。

## 决定

选 1。工程文件是纯文本，多人改不容易冲突；`RefillCore` 和 `CodexAgent` 不依赖苹果的界面框架，在 Linux 上也能编译、测试，端到端测试也就能在便宜的机器上跑。

## 后果

- 界面预览和 String Catalog 用不了，文案写在 `.strings` 文件里。
- 图标、`Info.plist`、签名都由脚本处理，要自己检查打出来的包。
- App 退出就不再自动继续。这正是 PRD 7.5 要的。
