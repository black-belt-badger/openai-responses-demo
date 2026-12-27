# openai-responses-demo

Command-line example with offline preview and live text generation. A community project from Black Belt Badger.

Build and run the offline suite with `stack test` (Stack 3.11.1, GHC 9.10.3).

Preview the JSON locally with `stack run -- preview MODEL "Say hello"`. To send the same request, set OPENAI_API_KEY in your environment and use `stack run -- live MODEL "Say hello"` with a model your account can access. Live mode makes a billable API call.

Related packages: [api](https://github.com/black-belt-badger/openai-responses-api), [client](https://github.com/black-belt-badger/openai-responses-client). See [contributor guidance](CONTRIBUTING.md).

## Replay an offline response

Run `stack run -- replay < examples/text-response.json` to print both text segments in order. The file is a synthetic example of a successful response body. Replay uses the client's JSON decoder and the same output formatting as live mode. It reads standard input and requires no API key.
