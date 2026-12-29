# Usage

See the [package overview](../../README.md).

The CLI flushes stdout before reporting success. If a write or the final flush fails,
the CLI reports the I/O error on stderr and exits unsuccessfully. This includes
a pipe whose reader has already closed.
