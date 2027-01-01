# Current state

Preview, replay, replay-stream, tool-demo, http-demo and websocket-demo examples run offline. Live text, streaming and the bounded hosted smoke suite require explicit commands. Hspec runs all three smoke workflows against a local HTTP server. Refused and incomplete responses produce diagnostic output and a failing CLI exit status.

A successful CLI exit requires flushing stdout successfully. Linux CI checks
a writable file, a full device and a pipe whose reader has closed, using the installed CLI.

The three direct walkthrough commands for #21 open the packaged complete
response, refusal and interrupted stream in Brick. Each has a decoded text
view and a terminal outcome view. Pending delivery for the browser slice,
`walkthrough` opens a fixture list and lets users inspect multiple fixtures
in one terminal session. Back returns to the same fixture selection after
either a successful visit or a load error.

Pending delivery for the #21 local tool call slice, the browser also offers
Local tool call and `walkthrough tool-call` opens it directly. Each visit runs
the in-process `tool-demo` conversation once and displays its call,
continuation and final response as three steps.

Pending delivery for #18, the offline WebSocket demo observes peer failures
during the conversation and preserves an established client error during peer teardown.

Pending delivery for #39, the Demo 0.2.0.0 source release targets API and
Client 0.2 and includes its offline CLI checks. Stack and CI enable strict
compiler warnings. The default Cabal build uses `-Wall`. The installed
walkthroughs load their data from the package installation. See the
[source release guide](../docs/developer/demo-source-release.md) for the offline
archive qualification.

Pending delivery for #48, `http-demo compaction` replays the ordered
standalone compaction window and one new user message on loopback.
The peer checks the full request, including the retained ID and opaque
content. Unsupported windows fail before any continuation.
