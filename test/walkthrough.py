"""Exercise the installed walkthroughs in an xterm-compatible pseudo-terminal."""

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


def check(executable, cwd, scenario, label, detail, outcome, *, datadir=None):
    env = offline_env()
    if datadir is not None:
        env["openai_responses_demo_datadir"] = str(datadir)

    pid, terminal = pty.fork()
    if pid == 0:
        try:
            termios.tcsetwinsize(0, (16, 24))
            os.chdir(cwd)
            os.execve(executable, [executable, "walkthrough", scenario], env)
        except OSError as error:
            print(error, file=sys.stderr, flush=True)
            os._exit(127)

    deadline = time.monotonic() + 10
    status = None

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
        expect(label, *detail)
        os.write(terminal, b"\x1bOB")  # Down in xterm application cursor mode
        expect(b"> Terminal outcome", *outcome)
        termios.tcsetwinsize(terminal, (24, 80))
        # This line wraps at the initial width. The redraw must preserve the selection.
        expect(b"> Terminal outcome", *outcome, b"Up/Down: select. q or Esc: quit.")
        os.write(terminal, b"\x1bOA")  # Up
        expect(label, *detail)
        os.write(terminal, b"q")

        while time.monotonic() < deadline:
            exited, result = os.waitpid(pid, os.WNOHANG)
            if exited:
                status = result
                break
            time.sleep(0.01)
        if status is None:
            raise AssertionError("Walkthrough did not exit after q")
        if os.waitstatus_to_exitcode(status) != 0:
            raise AssertionError(f"Walkthrough exited with wait status {status}")
    finally:
        if status is None:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
        os.close(terminal)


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
