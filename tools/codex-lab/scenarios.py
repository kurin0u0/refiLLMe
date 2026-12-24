"""End-to-end tests: a real Codex runs into a made-up quota, and refillctl has to get it going again, once.

    python3 scenarios.py --codex <path of codex> --refillctl <path of refillctl> [name ...]

The names X1 to X8 are those of docs/codex-auto-continue/tdd-opus.md.
"""

import argparse
import concurrent.futures
import os
import sys
import time
import traceback

from lab import Failure, Lab, until


def check(condition, what):
    if not condition:
        raise Failure(what)


def stop_at_quota(lab, desktop, seconds, said="Water the plants", **more):
    """A conversation that did one turn and then ran into the limit."""
    conversation = desktop.start(lab.work, **more)
    check(desktop.say(conversation, "Hello")["status"] == "completed", "the first turn did not work")
    lab.backend.use_up(seconds)
    turn = desktop.say(conversation, said)
    check(turn["status"] == "failed" and turn["error"]["codexErrorInfo"] == "usageLimitExceeded", f"no quota stop: {turn}")
    return conversation


def continued_once(lab, app, conversation, seconds=60):
    app.wait_for(conversation, seconds, outcome="continued")
    until("end of the new turn", lambda: lab.turns(conversation)[-1]["status"] == "completed", 20)
    # Long enough for a second message to show up.
    time.sleep(12)
    check(lab.sent(conversation) == 1, f"{lab.sent(conversation)} messages instead of 1")


def x1_continues_once(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 8)
    stopped = time.time()
    record = app.wait_for(conversation, 30, phase="waiting")
    print(f"  in the list after {time.time() - stopped:.1f} s")
    check(record["window"] == "fiveHour" and abs(record["resetsAt"] - lab.backend.says_until) < 2, f"wrong reset: {record}")
    check(record["access"] == "limited", f"wrong access: {record}")
    check(lab.saved(conversation)["stop"]["title"] == "garden", "wrong name")
    continued_once(lab, app, conversation)
    before, after = lab.entries(conversation, "turn_context")[-2:]
    for key in ("model", "cwd", "approval_policy", "sandbox_policy", "permission_profile"):
        check(before.get(key) == after.get(key), f"{key} changed")
    check(app.notices == ["waiting", "continued"], f"notices: {app.notices}")


def x2_not_back_in_time(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = desktop.start(lab.work)
    lab.backend.use_up(20, says=4)
    desktop.say(conversation, "Water the plants")
    app.wait_for(conversation, 30, phase="waiting")
    time.sleep(max(0, lab.backend.opens_at - time.time()))
    check(lab.sent(conversation) == 0, "sent before the quota was back")
    continued_once(lab, app, conversation)


def x3_subtasks_stop_too(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = desktop.start(lab.work)
    lab.backend.use_up(10)
    lab.backend.requests_left = 1
    check(desktop.say(conversation, "SPAWN TWO helpers")["status"] == "failed", "the main conversation did not stop")
    continued_once(lab, app, conversation)
    check(len(app.records) == 1, f"{len(app.records)} records")


def x3_only_subtasks_stop(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = desktop.start(lab.work)
    lab.backend.use_up(12)
    lab.backend.only_subtasks = True
    check(desktop.say(conversation, "SPAWN TWO helpers")["status"] == "completed", "the main conversation did not finish")
    continued_once(lab, app, conversation)
    check(len(app.records) == 1, f"{len(app.records)} records")


def x4_killed_after_sending(lab):
    """The message is in the queue, but the app never hears of it."""
    sent = lab.path("sent")
    slow = lab.script("codex-slow", f'"{lab.codex}" "$@"; code=$?\n[ "$1" = queue ] && touch "{sent}" && sleep 60\nexit $code')
    desktop, app = lab.desktop(), lab.app(codex=slow)
    conversation = stop_at_quota(lab, desktop, 5)
    until("message", lambda: os.path.exists(sent), 60)
    app.kill()
    app = lab.app()
    continued_once(lab, app, conversation)


def x4_killed_before_sending(lab):
    """Nobody can tell whether the message went out, so it must not be sent again."""
    about_to = lab.path("about-to")
    stuck = lab.script("codex-stuck", f'[ "$1" = queue ] && touch "{about_to}" && exec sleep 60\nexec "{lab.codex}" "$@"')
    desktop, app = lab.desktop(), lab.app(codex=stuck)
    conversation = stop_at_quota(lab, desktop, 5)
    until("attempt", lambda: os.path.exists(about_to), 60)
    app.kill()
    app = lab.app()
    app.wait_for(conversation, 30, phase="attention", reason="unclear")
    time.sleep(12)
    check(lab.sent(conversation) == 0, "sent although nobody could tell")


def x5_error_after_queueing(lab):
    failing = lab.script("codex-failing", f'"{lab.codex}" "$@"; code=$?\n[ "$1" = queue ] && exit 101\nexit $code')
    desktop, app = lab.desktop(), lab.app(codex=failing)
    conversation = stop_at_quota(lab, desktop, 5)
    continued_once(lab, app, conversation)


def x6_user_was_faster(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 15)
    app.wait_for(conversation, 30, phase="waiting")
    lab.backend.give_back()
    check(desktop.say(conversation, "I am back")["status"] == "completed", "the user's own turn did not work")
    app.wait_for(conversation, 30, outcome="continuedByUser")
    time.sleep(20)
    check(lab.sent(conversation) == 0, "sent although the user had already continued")


def x6_users_message_was_queued_first(lab):
    """The user has queued a message as well, and it comes before ours."""
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 6)
    desktop.close()
    lab.queue(conversation, "SLOWLY water the plants")
    app.wait_for(conversation, 60, phase="queued")
    lab.desktop().resume(conversation)
    app.wait_for(conversation, 40, outcome="continuedByUser")
    time.sleep(20)
    check(lab.sent(conversation) == 0, "ours ran after the user's")


def x7_compressed_log(lab):
    lab.settings(continuesAfterWeekly=True)
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 25)
    app.wait_for(conversation, 20, phase="waiting")
    desktop.close()
    # Codex compresses logs that have not been touched for a week.
    log, week_ago = lab.log(conversation), time.time() - 8 * 86400
    os.utime(log, (week_ago, week_ago))
    desktop = lab.desktop()
    desktop.ask("rollout/compress")
    until("compressed log", lambda: lab.log(conversation).endswith(".zst"), 20)
    app.wait_for(conversation, 60, phase="queued")
    desktop.resume(conversation)
    continued_once(lab, app, conversation)


def x8_not_loaded(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 5)
    desktop.close()
    links = until("link", lambda: lab.links, 60)
    check(links == [f"codex://threads/wake/{conversation} background"], f"opened {links}")
    lab.desktop().resume(conversation)
    continued_once(lab, app, conversation)


def quit_takes_message_back(lab):
    desktop, app = lab.desktop(), lab.app(speed=5)
    conversation = stop_at_quota(lab, desktop, 5)
    desktop.close()
    app.wait_for(conversation, 60, phase="queued")
    check(app.quit(), "something was left behind")
    lab.desktop().resume(conversation)
    time.sleep(15)
    check(lab.sent(conversation) == 0, "the message ran after quitting")
    app = lab.app()
    continued_once(lab, app, conversation)


def one_after_another(lab):
    """7.2 and 9.7: several conversations are due at once."""
    desktop, app = lab.desktop(), lab.app()
    first = stop_at_quota(lab, desktop, 12)
    second = desktop.start(lab.work)
    desktop.say(second, "Plant the seeds")
    for conversation in (first, second):
        app.wait_for(conversation, 90, outcome="continued")
    time.sleep(12)
    check([lab.sent(first), lab.sent(second)] == [1, 1], "not exactly one message each")


def weekly_only_reminds(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = desktop.start(lab.work)
    lab.backend.use_up(6, weekly=True)
    desktop.say(conversation, "Water the plants")
    app.wait_for(conversation, 30, phase="remindOnly", reason="weekly", window="weekly")
    time.sleep(20)
    check(lab.sent(conversation) == 0, "sent after a weekly limit")


def full_access_only_reminds(lab):
    desktop, app = lab.desktop(), lab.app()
    conversation = stop_at_quota(lab, desktop, 5, sandbox="danger-full-access", approvalPolicy="never")
    app.wait_for(conversation, 30, phase="remindOnly", reason="fullAccess", access="full")
    time.sleep(15)
    check(lab.sent(conversation) == 0, "sent although the user has not allowed it")


def self_check(lab):
    """10.3: a real Codex passes, with a log to read and without; one that has lost a command does not."""
    def check_app(codex):
        app = lab.path(f"{os.path.basename(codex)}.app")
        os.makedirs(f"{app}/Contents/Resources")
        os.symlink(codex, f"{app}/Contents/Resources/codex")
        done = lab.refill("check", app)
        print("  " + done.stdout.strip().replace("\n", ", "))
        return done.returncode == 0, done.stdout

    check(check_app(lab.codex)[0], "not fine without a conversation")
    desktop = lab.desktop()
    conversation = stop_at_quota(lab, desktop, 5)
    fine, output = check_app(lab.script("codex-again", f'exec "{lab.codex}" "$@"'))
    check(fine and "logs by nobody" not in output, "not fine with a conversation")
    check(lab.sent(conversation) == 0 and len(lab.turns(conversation)) == 2, "the check has done something to the conversation")
    fine, output = check_app(lab.script("codex-changed", f'[ "$1" = queue ] && exec "{lab.codex}" exec --help\nexec "{lab.codex}" "$@"'))
    check(not fine and "codex queue has changed" in output, "a missing command was not noticed")


def connection_test(lab):
    """10.1: the message of the test button gets its answer, or is taken back when nobody is there."""
    desktop = lab.desktop()
    conversation = desktop.start(lab.work)
    check(desktop.say(conversation, "Hello")["status"] == "completed", "the first turn did not work")

    def test(limit):
        done = lab.refill("test", "--state", lab.state, "--codex", lab.codex, "--conversation", conversation, "--open", lab.opener, "--limit", str(limit))
        steps = done.stdout.splitlines()
        print("  " + ", ".join(steps))
        return steps

    check(test(60)[-1].startswith("passed"), "the test did not pass")
    check(lab.sent(conversation) == 1, f"{lab.sent(conversation)} messages instead of 1")
    desktop.close()
    check(test(40)[-1] == "stuck at start: notStarted(isTakenBack: true)", "nobody was there, and yet")
    check(lab.links == [f"codex://threads/wake/{conversation} background"], f"opened {lab.links}")
    lab.desktop().resume(conversation)
    time.sleep(12)
    check(lab.sent(conversation) == 1, "the second message was not taken back")
    # The app has the list. A second program must not send anything next to it.
    app = lab.app()
    until("app", lambda: app.lines, 20)
    check(test(40) == [] and lab.sent(conversation) == 1, "it went past the lock")
    check(app.quit(), "something was left behind")
    lab.backend.use_up(60)
    check("exhausted" in test(40)[-1], "it did not notice that the quota is used up")


SCENARIOS = {
    "X1": x1_continues_once, "X2": x2_not_back_in_time, "X3": x3_subtasks_stop_too, "X3b": x3_only_subtasks_stop,
    "X4": x4_killed_after_sending, "X4b": x4_killed_before_sending, "X5": x5_error_after_queueing, "X6": x6_user_was_faster,
    "X6b": x6_users_message_was_queued_first,
    "X7": x7_compressed_log, "X8": x8_not_loaded, "quit": quit_takes_message_back, "order": one_after_another,
    "weekly": weekly_only_reminds, "full-access": full_access_only_reminds, "check": self_check, "test": connection_test,
}


def run(name, codex, refillctl):
    began = time.monotonic()
    with Lab(codex, refillctl) as lab:
        try:
            SCENARIOS[name](lab)
            problem = None
        except Exception as error:  # noqa: BLE001 - every kind of trouble is a failed test
            problem = str(error) if isinstance(error, Failure) else traceback.format_exc()
            for program in lab.programs:
                for line in getattr(program, "lines", [])[-12:]:
                    problem += f"\n      {line}"
    print(f"{'ok    ' if problem is None else 'FAILED'} {name:12} {time.monotonic() - began:5.1f} s{'' if problem is None else '  ' + problem}", flush=True)
    return problem is None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--codex", required=True)
    parser.add_argument("--refillctl", required=True)
    parser.add_argument("--at-once", type=int, default=4)
    parser.add_argument("names", nargs="*", metavar="name", help=", ".join(SCENARIOS))
    options = parser.parse_args()
    names = options.names or list(SCENARIOS)
    codex, refillctl = os.path.abspath(options.codex), os.path.abspath(options.refillctl)
    with concurrent.futures.ThreadPoolExecutor(options.at_once) as pool:
        results = list(pool.map(lambda name: run(name, codex, refillctl), names))
    print(f"{sum(results)} of {len(results)} passed")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
