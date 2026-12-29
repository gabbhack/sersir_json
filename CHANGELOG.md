# Changelog

## Unreleased

- [Enable Simdfony for long JSON strings](docs/performance.md#use-simdfony-for-long-strings)
  when reading or writing on amd64 C. The default build and its dependencies
  are unchanged.

## 1.0.0-rc.1

- [Read and write JSON](docs/guide.md) in memory or on a blocking stream.
- [Choose how to store text](docs/guide.md#choose-a-string-lifetime) and
  [reuse an output buffer](docs/performance.md).
- [Try the examples](examples/README.md) for aliases, streams and diagnostics.
