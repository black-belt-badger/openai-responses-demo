# Current state

Preview, replay, replay-stream, tool-demo, http-demo and websocket-demo examples run offline. Live text, streaming and the bounded hosted smoke suite require explicit commands. Hspec runs all three smoke workflows against a local HTTP server. Refused and incomplete responses produce diagnostic output and a failing CLI exit status.

A successful CLI exit requires flushing stdout successfully. Linux CI checks
a writable file, a full device and a pipe whose reader has closed, using the installed CLI.

The interrupted-stream slice of #21 opens the packaged SSE fixture in Brick
and lets users inspect partial text and the interrupted outcome separately.
The refusal slice uses the same controls to show a decoded refusal and its
relationship to wire status `completed`. Pending delivery for the complete
response slice of #21, users can inspect the ordered answer segments and
completion outcome from the packaged text response.

Pending delivery for #18, the offline WebSocket demo observes peer failures
during the conversation and preserves an established client error during peer teardown.
