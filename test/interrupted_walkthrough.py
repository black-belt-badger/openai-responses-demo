"""Exercise the installed walkthrough in an xterm-compatible pseudo-terminal."""

import errno
import os
from pathlib import Path
import pty
import select
import signal
import sys
import tempfile
import termios
import time


def check(executable, cwd):
    env = {**os.environ, "TERM": "xterm", "LC_ALL": "C"}
    for name in ("openai_responses_demo_datadir", "OPENAI_API_KEY", "OPENAI_RUN_LIVE"):
        env.pop(name, None)

    pid, terminal = pty.fork()
    if pid == 0:
        try:
            termios.tcsetwinsize(0, (16, 24))
            os.chdir(cwd)
            os.execve(executable, [executable, "walkthrough", "interrupted"], env)
        except OSError as error:
            print(error, file=sys.stderr, flush=True)
            os._exit(127)

    deadline = time.monotonic() + 10
    status = None

    def expect(*fragments):
        output = bytearray()
        while not all(fragment in output for fragment in fragments):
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
        expect(b"> Partial text", b"Partial answer")
        os.write(terminal, b"\x1bOB")  # Down in xterm application cursor mode
        expect(b"> Terminal outcome", b"Interrupted")
        termios.tcsetwinsize(terminal, (24, 80))
        # This line wraps at the initial width. The redraw must preserve the selection.
        expect(b"> Terminal outcome", b"Up/Down: select. q or Esc: quit.")
        os.write(terminal, b"\x1bOA")  # Up
        expect(b"> Partial text", b"Partial answer")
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


if __name__ == "__main__":
    executable = str(Path(sys.argv[1]).resolve(strict=True))
    with tempfile.TemporaryDirectory() as cwd:
        check(executable, cwd)
