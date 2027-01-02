# Changelog

## 1.0.0-rc.3

- Enforce `maxStringBytes` while decoding escaped object keys, including
  keys passed to unknown-field handlers.
- Report `outOfRange` when a document or stream buffer cannot grow.
  Keep `toJsonInto` output empty on failure, even when a custom codec
  retains the buffer in its error message.
- Check the next token before the depth limit and keep mutable token
  readers compatible with Nimony `07234cbd`.
- Import [stream operations](docs/architecture.md) from `sersir_json/io`.
  Internal buffer hooks are no longer exported by that module.

## 1.0.0-rc.2

- Report `invalidSyntax` for unquoted object keys and incomplete reads by
  custom codecs. Check each streamed array item before delivering it to
  the consumer.
- Speed up reading and writing strings with frequent escapes, writing short
  fragments to streams and parsing more decimals with exact operands.
  These changes also apply to the default build.
- [Enable Simdfony for long JSON strings](docs/performance.md#use-simdfony-for-long-strings)
  to scan delimiters and validate UTF-8 on amd64 C. The default scanner
  and dependencies are unchanged.

## 1.0.0-rc.1

- [Read and write JSON](docs/guide.md) in memory or on a blocking stream.
- [Choose how to store text](docs/guide.md#choose-a-string-lifetime) and
  [reuse an output buffer](docs/performance.md).
- [Try the examples](examples/README.md) for aliases, streams and diagnostics.
