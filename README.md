# openai-responses-demo

Command-line example with offline preview and live text generation. A community project from Black Belt Badger.

Build and run the offline suite with `stack test` (Stack 3.11.1, GHC 9.10.3).

Preview the JSON locally with `stack run -- preview MODEL "Say hello"`. To send the same request, set OPENAI_API_KEY in your environment and use `stack run -- live MODEL "Say hello"` with a model your account can access. Live mode makes a billable API call.

Related packages: [api](https://github.com/black-belt-badger/openai-responses-api), [client](https://github.com/black-belt-badger/openai-responses-client). See [contributor guidance](CONTRIBUTING.md).

## Replay an offline response

Run `stack run -- replay < examples/text-response.json` to print both text segments in order. The file is a synthetic example of a successful response body. Replay uses the client's JSON decoder and the same output formatting as live mode. It reads standard input and requires no API key.

## Outcomes and streaming

Replay `examples/refusal.json` or `examples/incomplete.json` to see the CLI report refusal text or an incomplete reason on stderr and exit unsuccessfully. Available partial text goes to stdout. For live incremental text, run `stack run -- stream MODEL PROMPT`. Text deltas remain provisional until a terminal event arrives.

Run `stack run -- replay-stream < examples/interrupted.sse` to replay an interrupted SSE stream offline. The fixture delivers two text deltas and ends before a terminal event. The CLI writes `Partial answer` to stdout, reports `Interrupted` on stderr and exits 1.

## Offline walkthroughs

Run `openai-responses-demo walkthrough` in a terminal, or use `stack run -- walkthrough` from the checkout. Use Up and Down to select Complete, Refusal, Interrupted or Local tool call, then press Enter to open it. Use Up and Down to move between the steps of the selected walkthrough.

Press `b` to return to the list with the same fixture selected. This also works if a fixture fails to open. Resizing preserves your selection. Press `q` or Esc to quit from either screen.

You can also open a single fixture directly by appending its name to either launch command.

| Name | What to inspect |
| --- | --- |
| `complete` | Both decoded answer segments in order and the `Completed` outcome. |
| `refusal` | The decoded refusal and its wire status of `completed`. |
| `interrupted` | The partial text `Partial answer` and the `Interrupted` outcome after the stream ends before a terminal event. |
| `tool-call` | The decoded tool call, the continuation sent to the local partner and the completed final response. |

Run `openai-responses-demo walkthrough tool-call` or `stack run -- walkthrough tool-call` to open the local conversation directly. It runs once each time you open it. The direct commands use Up and Down to switch views and `q` or Esc to quit. All installed walkthrough commands can run from any working directory.

See the [Brick walkthrough learning note](docs/developer/brick-walkthrough.md) for the code behind the interaction.

## Two-turn function call

Run `stack run -- tool-demo` offline. The synthetic first response asks the local Haskell function to double 21. The demo parses the arguments, computes 42 and submits it with the original call ID and previous response ID. The fixture checks both IDs and the output before returning the final answer. The offline test suite also exercises the same workflow through the HTTP client on loopback.

## Responses HTTP examples

These commands exercise the stable client against a local HTTP peer and require no API key.

| Command | What to expect |
| --- | --- |
| `stack run -- http-demo paginated-inputs` | Prints `msg_1`, `msg/2` and `msg_3` in order. The client follows the first page’s cursor and stops at the nonempty final page. |
| `stack run -- http-demo compaction` | Compacts history for `resp_history`, then sends the retained user message, opaque compaction item and one new user message in order to the local peer. Prints `cmp_demo item_compacted` after the continuation succeeds. |
| `stack run -- http-demo lifecycle` | Creates a background response, retrieves it, cancels it, retrieves it again, and deletes it. A final retrieval verifies the expected 404 and prints its request ID, `req_demo`. |

## Responses WebSocket examples

Both commands start a synthetic peer on an ephemeral loopback port and use the Responses client to connect to it. They run offline without an API key. A peer exception during a pending conversation is reported immediately. If the conversation has already failed, its diagnostic takes precedence over a peer exception during teardown.

- `stack run -- websocket-demo continuation` sends two turns on one connection. The peer returns an `opening_time` function call, then checks the previous response ID, call ID and local result `09:00` in the continuation. The CLI prints the final response ID, `resp_final`, and exits 0.
- `stack run -- websocket-demo abrupt-close` prints `Partial answer` from a text delta. The peer drops the TCP connection before sending a terminal event or WebSocket close frame. The CLI reports `SocketInterrupted` on stderr and exits 1.

## Opt-in hosted smoke tests

Set `OPENAI_API_KEY` in the environment. With a model supporting text, streaming and function calling, run `OPENAI_RUN_LIVE=1 stack run -- live-tests MODEL`. This makes up to four billable POST requests, with a 256-output-token cap per request. The first tool response is stored for the follow-up by ID. The suite checks nonempty text, agreement between streaming deltas and final text, and the final tool answer. After trimming surrounding whitespace, the check accepts `42` or `The result of doubling 21 is 42.`. Normal CI uses a loopback server and a dummy credential.

The offline rehearsal in `test/WorkflowSpec.hs` runs the same smoke workflow
against loopback and checks the four POSTs, their storage flags and token caps,
the tool call and result IDs, and the agreement between SSE deltas and the
terminal response. It observes the stored ID only after the client reads the
creation response, then tries one typed deletion of that ID. A successful
deletion requires the matching ID, `response.deleted` and `deleted: true`.
A lost creation reply leaves the ID unknown. A failed cleanup stays visible
alongside the original workflow outcome. [Response deletion](https://developers.openai.com/api/reference/resources/responses/methods/delete)

Before Demo #40, qualify a separate operator runner that captures the ID from
the delivered third response before tool argument validation. Retain the ID
and whether cleanup was attempted. The current `live-tests` command returns
the smoke outcome alone. If the third POST might have succeeded and its
response was lost, leave cleanup unresolved and avoid repeating the POST.
Check the chosen project's retention settings before the hosted rehearsal.
[OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data)
