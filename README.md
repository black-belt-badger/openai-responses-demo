# openai-responses-demo

Command-line example with offline preview and live text generation. A community project from Black Belt Badger.

Build and run the offline suite with `stack test` (Stack 3.11.1, GHC 9.10.3).

Preview the JSON locally with `stack run -- preview MODEL "Say hello"`. To send the same request, set OPENAI_API_KEY in your environment and use `stack run -- live MODEL "Say hello"` with a model your account can access. Live mode makes a billable API call.

Related packages: [api](https://github.com/black-belt-badger/openai-responses-api), [client](https://github.com/black-belt-badger/openai-responses-client). See [contributor guidance](CONTRIBUTING.md).
