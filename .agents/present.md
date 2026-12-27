# Current state

Command-line example with offline preview and live text generation. The initial scope covers non-streaming text requests. The required suite uses offline examples and properties.

The replay command decodes successful response bodies from standard input with the client library. CI exercises the CLI with the bundled synthetic example and malformed JSON.
