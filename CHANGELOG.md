# Changelog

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
