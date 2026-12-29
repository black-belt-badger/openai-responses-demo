# Current state

Preview, replay, replay-stream, tool-demo, http-demo and websocket-demo examples run offline. Live text, streaming and the bounded hosted smoke suite require explicit commands. Hspec runs all three smoke workflows against a local HTTP server. Refused and incomplete responses produce diagnostic output and a failing CLI exit status.
