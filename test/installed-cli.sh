#!/usr/bin/env bash
set -euo pipefail

demo=$(realpath -- "${1:?usage: installed-cli.sh DEMO-EXECUTABLE}")
suite=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
fixtures="$suite/../examples"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd -- "$scratch"
unset OPENAI_API_KEY OPENAI_RUN_LIVE openai_responses_demo_datadir

"$demo" preview fixture 'Say hello' | python3 -c '
import json, sys
assert json.load(sys.stdin) == {"model": "fixture", "input": "Say hello"}
'

printf '%s\n' "Replay synthetic responses"
"$demo" replay < "$fixtures/text-response.json" > actual.txt
printf '%s\n' 'Hello from the offline fixture.' 'Second text segment.' | diff -u - actual.txt

printf '%s\n' "Reject malformed replay JSON"
status=0
"$demo" replay <<< '{' > actual.txt 2> reason || status=$?
test "$status" -eq 1
test ! -s actual.txt
grep -q '^Unexpected end-of-input' reason

test "$("$demo" tool-demo)" = 42
printf '%s\n' "Reject a refused response"
status=0
"$demo" replay < "$fixtures/refusal.json" > actual.txt 2> reason || status=$?
test "$status" -eq 1
test ! -s actual.txt
printf '%s\n' 'Refusal: I cannot help with that.' 'Response refused.' | diff -u - reason
printf '%s\n' "Reject an incomplete response"
status=0
"$demo" replay < "$fixtures/incomplete.json" > partial 2> reason || status=$?
test "$status" -eq 1
printf 'Partial answer\n' | diff -u - partial
printf '%s\n' 'Response status: Incomplete (Just "max_output_tokens")' | diff -u - reason
status=0
"$demo" replay-stream < "$fixtures/interrupted.sse" > partial 2> reason || status=$?
test "$status" -eq 1
printf 'Partial answer\n' | diff -u - partial
printf 'Interrupted\n' | diff -u - reason
status=0
env -u OPENAI_RUN_LIVE -u OPENAI_API_KEY "$demo" live-tests fixture > actual.txt 2> reason || status=$?
test "$status" -eq 1
test ! -s actual.txt
printf '%s\n' 'Set OPENAI_RUN_LIVE=1 to opt into four billable requests.' | diff -u - reason

printf '%s\n' "Check CLI output delivery"
"$demo" tool-demo > actual.txt 2> reason
printf '42\n' | diff -u - actual.txt
test ! -s reason
exec 3>/dev/full
if "$demo" tool-demo >&3 2> reason; then
  echo "tool-demo reported success writing to /dev/full" >&2
  exit 1
fi
test -s reason
python3 "$suite/preclosed_pipe.py" "$demo"

printf '%s\n' "Run WebSocket examples against loopback"
"$demo" websocket-demo continuation > actual.txt 2> reason
printf 'resp_final\n' | diff -u - actual.txt
test ! -s reason
status=0
"$demo" websocket-demo abrupt-close > actual.txt 2> reason || status=$?
test "$status" -eq 1
printf 'Partial answer\n' | diff -u - actual.txt
printf 'SocketInterrupted\n' | diff -u - reason

printf '%s\n' "Run HTTP examples against loopback"
"$demo" http-demo paginated-inputs > actual.txt 2> reason
printf '%s\n' msg_1 'msg/2' msg_3 | diff -u - actual.txt
test ! -s reason
"$demo" http-demo compaction > actual.txt 2> reason
printf 'cmp_demo item_compacted\n' | diff -u - actual.txt
test ! -s reason
"$demo" http-demo lifecycle > actual.txt 2> reason
printf 'resp_job %s\n' queued in_progress cancelled cancelled deleted '404 req_demo' | diff -u - actual.txt
test ! -s reason
