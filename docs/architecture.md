# Adapter boundaries

Sersir defines value codecs, errors, derivation, borrowing and sequence traversal.
This package defines the JSON wire representation and transport. No JSON imports
in models. Import `sersir` to declare and use models.

- [text](../src/sersir_json/text.nim): scan runs using bounded, unaligned
  word copies and byte masks. No alignment, padding or sentinel is required.
  The scalar tail locates the first special byte; non-ASCII runs still go
  through `validateUtf8`. Small key sets use length and byte comparisons;
  larger ones fall back to `sersir/keys.matchField`.
- [views](../src/sersir_json/views.nim): one reader for owned, retained and
  borrowed reads. Known plain field names are matched directly from slices;
  aliases map to one slot. Escaped names decode first. Unknown names, dynamic
  table keys and fallback `nextField` can require owned strings.
- [numbers](../src/sersir_json/numbers.nim): parse typed integers directly,
  checking the original length and digits for overflow. Short decimals with
  exactly representable operands round once in the target precision. Exponents
  and longer decimals use the standard parser after JSON grammar validation.
- [framing](../src/sersir_json/framing.nim): shared container grammar and skip
  traversal, included in both readers after scalar operations are defined.
  Unknown values use the same validation and budget as decoded values.
- [writer](../src/sersir_json/writer.nim): generic output over a string or
  buffered stream. For strings, reserve and fill a quoted run (including
  field separators) in one operation. Only validated plain `TextView` ranges
  bypass re-escaping. The writer holds the source while encoding a borrowed
  document and checks span bounds.
- [io](../src/sersir_json/io.nim): a separate `std/streams` import. A blocking
  read returning zero means EOF. Short reads are allowed, even inside Unicode
  escapes. Read tokens in place from the 4096-byte refill buffer. Copy only
  tokens crossing a refill into reusable scratch. A `readChars` callback can
  inspect plain text directly in either buffer. Escapes need decoded storage.
  Never retain a slice after the callback returns. Memory scales with the
  largest token, nesting, current item and caller state, not just the buffer
  size. A whole `readJson` result can occupy the entire input size. A single
  unbounded token can do so too.

The writer drains its fixed 4096-byte buffer incrementally, including when a
formatted number crosses a block boundary. Underlying stream exceptions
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

`bench/run.sh` builds `bench/strings.nim` twice per release backend (C and native). `-d:sersirJsonOwnedKeys`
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

## Compare codec changes

The same command runs [hotpaths](../bench/hotpaths.nim) with normal slice
lookup on each backend. It measures arrays of records, skipping unknown
fields, integer and decimal arrays, ASCII, Unicode, sparse and dense escapes,
buffer reuse and blocking `StringStream` I/O. Inputs are prepared before the
timed loops. Stream cases include stream construction. Allocation counts
include the destination and are totals across seven batches.

For a before/after comparison, use the same `bench/` sources, Nimony revision,
core and release flags with each adapter checkout. Alternate runs on the same
CPU, check the per-case checksums and compare medians across processes. Times
are machine-specific; the zero-allocation checks are not timing thresholds.
