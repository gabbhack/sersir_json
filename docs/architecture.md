# Adapter boundaries

Sersir defines value codecs, errors, derivation, borrowing and sequence traversal.
This package defines the JSON wire representation and transport. No JSON imports
in models. Import `sersir` to declare and use models.

- [views](../src/sersir_json/views.nim): one UTF-8 scanner for owned, retained
  and borrowed reads. State is local to the call. A known plain field name
  goes directly from an input slice to `sersir/keys.matchField`; aliases map
  to one slot. Escaped names decode first. Unknown names, dynamic table keys
  and fallback `nextField` can require owned strings.
- [framing](../src/sersir_json/framing.nim): shared container grammar and skip
  traversal, included in both readers after scalar operations are defined.
  Unknown values use the same validation and budget as decoded values.
- [writer](../src/sersir_json/writer.nim): generic output over a string or
  buffered stream. Escape arbitrary `openArray[char]` directly. Only validated
  plain `TextView` ranges bypass re-escaping. The writer holds the source while
  encoding a borrowed document and checks span bounds.
- [io](../src/sersir_json/io.nim): a separate `std/streams` import. A blocking
  read returning zero means EOF. Short reads are allowed, even inside Unicode
  escapes. One 4096-byte refill buffer feeds a reusable token buffer.
  The scalar scanner validates each token. A `readChars` callback can inspect
  plain text directly in the token buffer. Escapes need decoded storage.
  Never retain a slice after the callback returns. Memory scales with the largest token, nesting,
  current item and caller state, not just the buffer size. A whole `readJson`
  result can occupy the entire input size. A single unbounded token can do so too.

The writer drains its buffer incrementally. A scalar number can exceed the
4096-byte drain threshold by its formatted length. Underlying stream exceptions
become `ioFailure`. No transactional rollback, automatic flush, asynchronous I/O
or multi-document protocol.

## Decode limits

- `maxDepth` counts open objects and arrays up to a hard ceiling of 128.
  `maxItems` caps each container and `maxTotalItems` caps the sum of all
  counts. Each array element or object member costs one item. JSON bytes
  use integer arrays, so item limits apply and `maxBinaryBytes` has no effect.
- `maxStringBytes` counts decoded UTF-8 bytes per string, including keys
  and skipped text. A stream may buffer up to six source bytes per decoded
  byte plus quotes before checking the exact length.
- `maxInputBytes` includes whitespace, delimiters and raw escapes. A stream
  reads at most one byte past this limit to check for EOF. Earlier callback
  effects survive failure. Use this limit to bound long numeric tokens too.
- These limits bound wire input. Heap use also depends on models, codecs,
  retained input and consumer state. See the [example](../README.md#bound-untrusted-input)
  and [boundary tests](../tests/tlimits.nim).

## Reproduce the key comparison

`bench/run.sh` compiles release C and native twice. `-d:sersirJsonOwnedKeys`
disables only the optional `nextKnownField` capability, retaining the generic
string `case`. Both variants process the same four long keys (one alias), a
long unescaped value and three scalar values. Seven batches of 10,000 calls;
median time and total allocator calls. The benchmark-only memory module uses
stock atomic ARC and `-d:nimTypeNames` to read the thread's allocator counter.
It counts temporary blocks too, unlike live heap statistics.

Observed on Nimony `e5cbbd77`, Linux amd64, both backends:

| Mode | Owned keys, allocations/op | Slice lookup, allocations/op |
|---|---:|---:|
| `string` | 5 | 1 |
| `TextView` | 4 | 0 |
| `TextSpan` | 4 | 0 |

These are fixture results, not promises about other schemas or speed. The input
exists before timing. Escapes, sequences, errors, unknown fields, output buffers
and streams can allocate. Use [tests](../tests/tstreams.nim) for behavior, not
benchmarks as correctness tests.
