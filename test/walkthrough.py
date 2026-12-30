"""Exercise the installed walkthroughs in a Linux xterm-compatible pseudo-terminal."""

from contextlib import contextmanager
import errno
import json
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import sys
import tempfile
import termios
import time


def offline_env():
    env = {**os.environ, "TERM": "xterm", "LC_ALL": "C"}
    for name in ("openai_responses_demo_datadir", "OPENAI_API_KEY", "OPENAI_RUN_LIVE"):
        env.pop(name, None)

    return env


UP = b"\x1bOA"
DOWN = b"\x1bOB"


@contextmanager
def walkthrough_session(executable, cwd, *args, datadir=None, size=(16, 24), quit_key=b"q"):
    env = offline_env()
    if datadir is not None:
        env["openai_responses_demo_datadir"] = str(datadir)

    # Let the parent capture the initial terminal settings before Brick can change them.
    ready, start = os.pipe()
    pid, terminal = pty.fork()
    if pid == 0:
        try:
            os.close(start)
            os.read(ready, 1)
            os.close(ready)
            os.chdir(cwd)
            os.execve(executable, [executable, "walkthrough", *args], env)
        except OSError as error:
            print(error, file=sys.stderr, flush=True)
            os._exit(127)

    deadline = time.monotonic() + 10
    status = None
    os.close(ready)

    def expect(*fragments):
        output = bytearray()
        cursor = 0
        for fragment in fragments:
            while (position := output.find(fragment, cursor)) == -1:
                receive(output, fragments)
            cursor = position + len(fragment)

    def receive(output, fragments):
        remaining = max(0, deadline - time.monotonic())
        if not select.select([terminal], [], [], remaining)[0]:
            raise AssertionError(f"Timed out waiting for {fragments!r}. Saw {output!r}")
        try:
            chunk = os.read(terminal, 4096)
        except OSError as error:
            if error.errno != errno.EIO:
                raise
            chunk = b""
        if not chunk:
            raise AssertionError(f"Terminal closed waiting for {fragments!r}. Saw {output!r}")
        output.extend(chunk)
        if time.monotonic() >= deadline:
            raise AssertionError(f"Timed out waiting for {fragments!r}. Saw {output!r}")

    try:
        try:
            initial_settings = termios.tcgetattr(terminal)
            termios.tcsetwinsize(terminal, size)
            os.write(start, b"1")
        finally:
            os.close(start)

        yield terminal, expect
        os.write(terminal, quit_key)
        expect(b"\x1b[?1049l")  # Leave the xterm alternate screen.

        while time.monotonic() < deadline:
            exited, result = os.waitpid(pid, os.WNOHANG)
            if exited:
                status = result
                break
            time.sleep(0.01)
        if status is None:
            raise AssertionError(f"Walkthrough did not exit after {quit_key!r}")
        if os.waitstatus_to_exitcode(status) != 0:
            raise AssertionError(f"Walkthrough exited with wait status {status}")
        if termios.tcgetattr(terminal) != initial_settings:
            raise AssertionError("Walkthrough did not restore terminal settings")
    finally:
        if status is None:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
        os.close(terminal)


def check(executable, cwd, scenario, label, detail, outcome, *, datadir=None):
    with walkthrough_session(executable, cwd, scenario, datadir=datadir) as (terminal, expect):
        expect(label, *detail)
        os.write(terminal, DOWN)
        expect(b"> Terminal outcome", *outcome)
        termios.tcsetwinsize(terminal, (24, 80))
        # This line wraps at the initial width. The redraw must preserve the selection.
        expect(b"> Terminal outcome", *outcome, b"Up/Down: select. q or Esc: quit.")
        os.write(terminal, UP)
        expect(label, *detail)


def check_browser(executable, cwd):
    with walkthrough_session(executable, cwd, size=(24, 80)) as (terminal, expect):
        expect(b"> Complete", b"Refusal", b"Interrupted", b"Enter: open")
        os.write(terminal, b"\r")
        expect(b"> Answer text", b"Hello from the offline fixture.", b"Second text segment.")
        os.write(terminal, DOWN)
        expect(b"> Terminal outcome", b"Completed")
        os.write(terminal, b"b")
        expect(b"> Complete", b"Enter: open")

        os.write(terminal, DOWN)
        expect(b"> Refusal")
        os.write(terminal, b"\r")
        expect(b"> Refusal text", b"I cannot help with that.")
        os.write(terminal, DOWN)
        expect(b"> Terminal outcome", b"Response refused.", b"Wire status: completed")
        termios.tcsetwinsize(terminal, (20, 72))
        expect(b"> Terminal outcome", b"Wire status: completed", b"b: back")
        os.write(terminal, b"b")
        expect(b"> Refusal", b"Enter: open")
        os.write(terminal, b"\r")
        expect(b"> Refusal text", b"I cannot help with that.")
        os.write(terminal, b"b")
        expect(b"> Refusal", b"Enter: open")

        os.write(terminal, DOWN)
        expect(b"> Interrupted")
        os.write(terminal, b"\r")
        expect(b"> Partial text", b"Partial answer")
        os.write(terminal, DOWN)
        expect(b"> Terminal outcome", b"Interrupted")
        os.write(terminal, UP)
        expect(b"> Partial text", b"Partial answer")
        os.write(terminal, b"b")
        expect(b"> Interrupted", b"Enter: open")
        termios.tcsetwinsize(terminal, (24, 80))
        expect(b"> Interrupted", b"Enter: open")


def check_tool_call(terminal, expect):
    expect(b"> Tool call", b"double_integer", b"number = 21", b"call_id = call_demo")
    os.write(terminal, DOWN)
    expect(b"> Continuation", b'output = "42"', b"call_id = call_demo",
           b"previous_response_id = resp_first")
    os.write(terminal, DOWN)
    expect(b"> Final response", b"Answer: 42", b"Response ID: resp_final", b"Status: Completed")
    termios.tcsetwinsize(terminal, (20, 72))
    expect(b"> Final response", b"Answer: 42", b"Response ID: resp_final", b"Status: Completed")


def check_tool_browser(executable, cwd):
    with walkthrough_session(executable, cwd, size=(24, 80)) as (terminal, expect):
        expect(b"> Complete", b"Local tool call", b"Enter: open")
        os.write(terminal, DOWN + DOWN + DOWN)
        expect(b"> Local tool call")
        os.write(terminal, b"\r")
        check_tool_call(terminal, expect)
        os.write(terminal, b"b")
        expect(b"> Local tool call", b"Enter: open")
        os.write(terminal, b"\r")
        expect(b"> Tool call", b"double_integer", b"number = 21")
        os.write(terminal, b"b")
        expect(b"> Local tool call", b"Enter: open")
        os.write(terminal, UP)
        expect(b"> Interrupted")
        os.write(terminal, b"\r")
        expect(b"> Partial text", b"Partial answer")


def check_browser_recovery(executable, cwd):
    fixtures = Path(__file__).resolve().parents[1] / "examples"
    datadir = Path(cwd) / "browser-data"
    examples = datadir / "examples"
    examples.mkdir(parents=True)
    (examples / "refusal.json").write_bytes((fixtures / "refusal.json").read_bytes())

    def recover(diagnostic):
        with walkthrough_session(executable, cwd, datadir=datadir,
                                  size=(24, 80), quit_key=b"\x1b") as (terminal, expect):
            expect(b"> Complete", b"Enter: open")
            os.write(terminal, b"\r")
            expect(b"Cannot open Complete fixture", diagnostic, b"b: back")
            os.write(terminal, b"b")
            expect(b"> Complete", b"Enter: open")
            os.write(terminal, DOWN)
            expect(b"> Refusal")
            os.write(terminal, b"\r")
            expect(b"> Refusal text", b"I cannot help with that.")
            os.write(terminal, DOWN)
            expect(b"> Terminal outcome", b"Response refused.", b"Wire status: completed")

    recover(b"Cannot read complete fixture:")
    (examples / "text-response.json").write_text("{")
    recover(b"Cannot decode complete fixture:")

    # The stream decoder reports EOF without a terminal event even for non-SSE input.
    (examples / "interrupted.sse").write_text("not a recorded stream\n")
    env = {**offline_env(), "openai_responses_demo_datadir": str(datadir)}
    result = subprocess.run([executable, "walkthrough", "interrupted"], cwd=cwd,
                            env=env, capture_output=True, timeout=10)
    if (result.returncode, result.stdout, result.stderr) != (
        1, b"", b"Expected partial text before the interruption.\n"
    ):
        raise AssertionError(f"Unexpected result for an interruption without text: {result!r}")

    with walkthrough_session(executable, cwd, datadir=datadir, size=(24, 80)) as (terminal, expect):
        expect(b"> Complete", b"Enter: open")
        os.write(terminal, DOWN + DOWN)
        expect(b"> Interrupted")
        os.write(terminal, b"\r")
        expect(b"Cannot open Interrupted fixture", b"Expected partial text before the interruption.")
        os.write(terminal, b"b")
        expect(b"> Interrupted", b"Enter: open")
        os.write(terminal, UP)
        expect(b"> Refusal")
        os.write(terminal, b"\r")
        expect(b"> Refusal text", b"I cannot help with that.")


def check_refusal_overrides(executable, cwd):
    fixtures = Path(__file__).resolve().parents[1] / "examples"
    datadir = Path(cwd) / "data"
    override = datadir / "examples" / "refusal.json"
    override.parent.mkdir(parents=True)

    response = json.loads((fixtures / "refusal.json").read_text())
    response["output"][0]["content"][0]["refusal"] = "New refusal wording."
    override.write_text(json.dumps(response))
    check(executable, cwd, "refusal", b"> Refusal text", (b"New refusal wording.",),
          (b"Response refused.", b"Wire status: completed"), datadir=datadir)

    override.write_bytes((fixtures / "text-response.json").read_bytes())
    env = {**offline_env(), "openai_responses_demo_datadir": str(datadir)}
    result = subprocess.run([executable, "walkthrough", "refusal"], cwd=cwd,
                            env=env, capture_output=True, timeout=10)
    if (result.returncode, result.stdout, result.stderr) != (
        1, b"", b"Expected the refusal fixture to contain a refusal.\n"
    ):
        raise AssertionError(f"Unexpected result for a completed answer: {result!r}")


def check_complete_overrides(executable, cwd):
    fixtures = Path(__file__).resolve().parents[1] / "examples"
    datadir = Path(cwd) / "complete-data"
    override = datadir / "examples" / "text-response.json"
    override.parent.mkdir(parents=True)
    env = {**offline_env(), "openai_responses_demo_datadir": str(datadir)}

    def expect_failure(diagnostic):
        result = subprocess.run([executable, "walkthrough", "complete"], cwd=cwd,
                                env=env, capture_output=True, timeout=10)
        if result.returncode != 1 or result.stdout or not result.stderr.startswith(diagnostic):
            raise AssertionError(f"Expected {diagnostic!r}. Got {result!r}")

    expect_failure(b"Cannot read complete fixture:")
    override.write_text("{")
    expect_failure(b"Cannot decode complete fixture:")

    response = json.loads((fixtures / "text-response.json").read_text())
    message = response["output"][1]
    first, second = message["content"]
    first["text"] = "New first answer."
    second["text"] = "New second answer."
    message["content"] = [second, first]
    override.write_text(json.dumps(response))
    check(executable, cwd, "complete", b"> Answer text", (b"New second answer.", b"New first answer."),
          (b"Completed",), datadir=datadir)

    message["content"].append({"type": "refusal", "refusal": "No."})
    override.write_text(json.dumps(response))
    expect_failure(b"Invalid complete fixture: Refusal:")


if __name__ == "__main__":
    executable = str(Path(sys.argv[1]).resolve(strict=True))
    with tempfile.TemporaryDirectory() as cwd:
        check(executable, cwd, "interrupted", b"> Partial text", (b"Partial answer",),
              (b"Interrupted",))
        check(executable, cwd, "refusal", b"> Refusal text", (b"I cannot help with that.",),
              (b"Response refused.", b"Wire status: completed"))
        check(executable, cwd, "complete", b"> Answer text",
              (b"Hello from the offline", b"fixture.", b"Second text segment."), (b"Completed",))
        check_refusal_overrides(executable, cwd)
        check_complete_overrides(executable, cwd)
        check_browser(executable, cwd)
        check_browser_recovery(executable, cwd)
        check_tool_browser(executable, cwd)
        with walkthrough_session(executable, cwd, "tool-call", size=(24, 80)) as (terminal, expect):
            check_tool_call(terminal, expect)
