# Usage

See the [package overview](../../README.md).

Open the offline browser with `openai-responses-demo walkthrough` or
`stack run -- walkthrough`. Select **Local tool call** with Up and Down,
then press Enter. To open it directly, run
`openai-responses-demo walkthrough tool-call` or `stack run -- walkthrough tool-call`.
Use Up and Down to inspect the call, continuation and final response.
Press `b` to return to the browser list or `q` or Esc to quit.

The CLI flushes stdout before reporting success. If a write or the final flush fails,
the CLI reports the I/O error on stderr and exits unsuccessfully. This includes
a pipe whose reader has already closed.

Run `openai-responses-demo http-demo compaction` to try standalone
compaction offline. The local peer returns a retained user message and an
opaque compaction item. The demo sends both items in order with one new
user message in a fresh request and prints `cmp_demo item_compacted`
after the peer accepts it.
