"""The packaged app on a Mac: a real Codex runs into a made-up quota, and refiLLMe has to get it going again, once.

    python3 on_mac.py --codex <path of codex> --app <path of refiLLMe.app> --pictures <folder>

Only for build machines: it puts a stand-in for ChatGPT into /Applications and replaces the list in Application Support.
"""

import argparse
import glob
import os
import plistlib
import shutil
import subprocess
import time

from lab import Failure, Lab, until
from scenarios import check, stop_at_quota

LIST = os.path.expanduser("~/Library/Application Support/refiLLMe")


def install_stand_in(codex):
    """The app looks for the command inside the desktop app. Nothing else of that is needed."""
    package = os.path.dirname(os.path.dirname(os.path.realpath(codex)))
    binary = glob.glob(f"{package}/../codex-darwin-*/vendor/*/bin/codex")[0]
    contents = "/Applications/ChatGPT.app/Contents"
    os.makedirs(f"{contents}/MacOS")
    os.makedirs(f"{contents}/Resources")
    os.symlink(os.path.realpath(binary), f"{contents}/Resources/codex")
    with open(f"{contents}/Info.plist", "wb") as file:
        plistlib.dump({"CFBundleIdentifier": "com.openai.codex", "CFBundleExecutable": "ChatGPT", "CFBundlePackageType": "APPL"}, file)
    Lab.write(f"{contents}/MacOS/ChatGPT", "#!/bin/sh\n")
    os.chmod(f"{contents}/MacOS/ChatGPT", 0o755)


def output(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout


def is_running():
    return output("pgrep", "-x", "refiLLMe") != ""


def keeps_awake():
    """Whether refiLLMe keeps the Mac from falling asleep by itself."""
    return any("(refiLLMe)" in line and "PreventUserIdleSystemSleep" in line for line in output("pmset", "-g", "assertions").splitlines())


def ask_windows(request):
    """Asks macOS about the windows of the app. The answer is empty when there is none, or none that fits."""
    return output("osascript", "-e", f'tell application "System Events" to tell process "refiLLMe" to {request}').strip()


def main_thread():
    """What the app is doing right now. When a step takes too long, this says whether and where it hangs."""
    report = output("sample", "refiLLMe", "1", "-mayDie")
    return report[report.find("Call graph:"):report.find("Total number in stack")]


def take_picture(folder, name):
    subprocess.run(["screencapture", "-x", os.path.join(folder, f"{name}.png")], check=True)


def outcome(lab, conversation):
    try:
        return lab.saved(conversation).get("outcome")
    except (OSError, IndexError, ValueError):
        return None


def phase(lab, conversation):
    try:
        return lab.saved(conversation)["phase"]
    except (OSError, IndexError, ValueError):
        return None


def run(lab, app, pictures):
    def open_app():
        subprocess.run(["open", "-n", "--env", f"CODEX_HOME={lab.home}", app], check=True)
        until("app", is_running, 20)

    open_app()
    desktop = lab.desktop()
    time.sleep(3)
    check(not keeps_awake(), "the Mac is kept awake although nothing waits")
    conversation = stop_at_quota(lab, desktop, 45)
    until("waiting conversation", lambda: phase(lab, conversation) == "waiting", 30)
    until("assertion", keeps_awake, 10)
    print("waits, and the Mac stays awake")

    # Somebody quits while the conversation waits: the app asks first.
    asking = subprocess.Popen(["osascript", "-e", 'tell application "refiLLMe" to quit'], stderr=subprocess.DEVNULL)
    until("question before quitting", lambda: ask_windows('get name of button "Quit" of window 1') or not is_running(), 30)
    check(is_running(), "it quit without asking")
    take_picture(pictures, "quit")
    # Not with a key, because that would go to whatever window is in front.
    ask_windows('click button "Quit" of window 1')
    until("end of the app", lambda: not is_running(), 30)
    asking.wait(10)
    check(phase(lab, conversation) == "waiting", "the list was not kept")
    check(not keeps_awake(), "the Mac is still kept awake")
    print("asks before quitting, and keeps the list")

    open_app()
    until("continued conversation", lambda: outcome(lab, conversation) == "continued", 200)
    until("end of the new turn", lambda: lab.turns(conversation)[-1]["status"] == "completed", 20)
    until("end of the assertion", lambda: not keeps_awake(), 20)
    # Long enough for a second message to show up.
    time.sleep(12)
    check(lab.sent(conversation) == 1, f"{lab.sent(conversation)} messages instead of 1")
    print("continued once, and the Mac may sleep again")

    with open(os.path.join(LIST, "refillme.log"), encoding="utf-8") as file:
        log = file.read()
    check("done continued" in log and "garden" not in log and conversation not in log, "the log is not as it should be:\n" + log)


def main():
    parser = argparse.ArgumentParser()
    for name in ("codex", "app", "pictures"):
        parser.add_argument(f"--{name}", required=True)
    options = parser.parse_args()
    if not os.environ.get("GITHUB_ACTIONS"):
        raise SystemExit("This replaces the list of refiLLMe on this Mac, so it only runs on a build machine.")
    install_stand_in(options.codex)
    shutil.rmtree(LIST, ignore_errors=True)
    os.makedirs(LIST)
    with Lab(options.codex, state=LIST) as lab:
        try:
            run(lab, options.app, options.pictures)
        except Failure:
            print(output("pmset", "-g", "assertions"))
            print(main_thread())
            take_picture(options.pictures, "failure")
            for name in sorted(os.listdir(LIST)):
                if name.endswith((".json", ".log")):
                    print(name, open(os.path.join(LIST, name), encoding="utf-8").read())
            raise
        finally:
            subprocess.run(["pkill", "-x", "refiLLMe"])


if __name__ == "__main__":
    main()
