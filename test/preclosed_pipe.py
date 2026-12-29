"""Exercise the installed CLI after its stdout pipe reader has gone away."""
import os
import subprocess
import sys


def check(executable, label, arguments):
    reader, writer = os.pipe()
    os.close(reader)
    with os.fdopen(writer, "wb") as sink:
        result = subprocess.run(
            [executable, *arguments],
            stdout=sink,
            stderr=subprocess.PIPE,
            env={**os.environ, "LC_ALL": "C"},
            timeout=10,
        )
    if result.returncode != 1 or b"Broken pipe" not in result.stderr:
        raise SystemExit(f"{label}: exit {result.returncode}, stderr {result.stderr!r}")


if __name__ == "__main__":
    check(sys.argv[1], "buffered final flush", ["tool-demo"])
    check(sys.argv[1], "large write", ["preview", "fixture", "A" * 32768])
