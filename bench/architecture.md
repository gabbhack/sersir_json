# Adapter boundaries

Sersir defines value codecs, errors, derivation, borrowing and sequence traversal.
This package defines the JSON wire representation and transport. No JSON imports
in models. Import `sersir` to declare and use models.

- [text](../src/sersir_json/text.nim) defaults to a [checked block scanner](../src/sersir_json/scan.nim)
  with statically checked input and result bounds. On C the first 40 bytes
  are scalar so a short string inside a long array need not classify and then
  replay an entire block. The following 32-byte reductions can vectorize.
  Native keeps an eight-byte prefix and looks up eight byte classes at a time.
  Both replay the first block containing a delimiter and handle the tail
  scalarly, excluding high bytes after the delimiter. A longer prefix trades
  some throughput near a block boundary for less speculation on short tokens;
  [shortstrings](../bench/shortstrings.nim) measures both sides of the cutoffs.
  `-d:sersirJsonFastScan`
  opts into [bounded raw loads](../src/sersir_json/fastscan.nim) and SSE2
  on amd64 C for runs of 32 bytes or more. Add `-d:sersirJsonNoSimd` for
  word loads without SSE2. Neither implementation needs padding. Compare
  both the stop offset and high-byte flag against the scalar oracle in
  [tscan](../tests/tscan.nim). Only bytes before the delimiter count.
- [views](../src/sersir_json/views.nim): one reader for owned, retained and
  borrowed reads. With schema plans, look past JSON whitespace for the predicted
  ASCII name, including quotes and colon. Only advance on a full match within
  the current buffer. Match other names via
  `sersir/keys.matchKey` after unescaping. A projection or perfect hash
  never replaces full equality. `nextMatchedField` returns a `MatchedField`, not a positional field.
  Aliases map to the same slot. Strict and hook-enabled readers own unknown
  names. Ordinary skips copy plain unknown names only for an error path;
  escaped keys may require decoded storage.
- [numbers](../src/sersir_json/numbers.nim): parse typed integers directly,
  checking the original length and digits for overflow. Short decimals with
  exactly representable operands round once in the target precision. Exponents
  and longer decimals use the standard parser after JSON grammar validation.
- [framing](../src/sersir_json/framing.nim): shared container grammar and skip
  traversal, included in both readers after scalar operations are defined.
  Unknown values use the same validation and budget as decoded values.
- [writer](../src/sersir_json/writer.nim): generic output over a string or
  buffered stream. Validate and size quoted strings before appending. Reserve
  a top-level string if it exceeds the available capacity. Pass plain runs and
  prequoted keys as read-only slices to `add`. Batch short runs and escapes in
  a local 256-byte array; only that array exposes a mutable view. Only
  validated plain `TextView` ranges bypass re-escaping. The writer holds the
  source while encoding a borrowed document and checks span bounds. The
  low-level two-argument `writer(source, output)` is a typed template: use
  `source` and `output` instead of `input` and `buf` for named arguments.
  It constructs a mutable cursor over a read-only input at the call site. [keyliteral](../src/sersir_json/keyliteral.nim)
  quotes static schema fields at compile time. Skip the leading comma when
  the actual emitted index is zero. Invalid names fail only when emitted.
  Dynamic maps and manually written keys still use normal quoting.
- [io](../src/sersir_json/io.nim): a separate `std/streams` import. A blocking
  read returning zero means EOF. Short reads are allowed, even inside Unicode
  escapes. Read tokens in place from the 4096-byte refill buffer. Copy only
  tokens crossing a refill into reusable scratch. A `readChars` callback can
  inspect plain text directly in either buffer. Escapes need decoded storage.
  Never retain a slice after the callback returns. To report errors when
  skipping an unknown value, retain a COW owner, not a slice, across refills.
  A refill can then detach the buffer. Memory scales with the
  largest token, nesting, current item and caller state, not just the buffer
  size. A whole `readJson` result can occupy the entire input size. A single
  unbounded token can do so too.

The writer drains a reusable string in 4096-byte blocks, including when a
formatted number crosses a block boundary. Check the initial reservation
before invoking a serializer or producer, and the separate float formatting
buffer before appending its digits. A failed allocation in either returns
`outOfRange`. `writeData` synchronously consumes the live bytes without a
temporary NUL-terminated copy. Underlying stream exceptions
become `ioFailure`. No transactional rollback, automatic flush, asynchronous I/O
or multi-document protocol.

## Decode limits

- `maxDepth` counts open objects and arrays up to a hard ceiling of 128.
  `maxItems` caps each container and `maxTotalItems` caps the sum of all
  counts. Each array element or object member costs one item. JSON bytes
  use integer arrays, so item limits apply and `maxBinaryBytes` has no effect.
- `maxStringBytes` counts decoded UTF-8 bytes per string, including keys
  and skipped text. Between refills the reader allows six source bytes per
  decoded byte, the opening quote and up to eleven bytes of an unfinished
  surrogate pair. At the next delimiter or end of input the shared decoder
  reports a budget overrun before a later malformed terminator.
- `maxInputBytes` includes whitespace, delimiters and raw escapes. A stream
  reads at most one byte past this limit to check for EOF. Earlier callback
  effects survive failure. Use this limit to bound long numeric tokens too.
- These limits bound wire input. Heap use also depends on models, codecs,
  retained input and consumer state. See the [diagnostic example](../examples/diagnostics.nim)
  and [boundary tests](../tests/tlimits.nim).

## Optional long-string writer

For an application that often writes several KiB of plain ASCII per string,
add this line to the application's Nimble file alongside its JSON dependency.

```nimble
requires "https://github.com/gabbhack/simdfony#50d3e138e660359194323f8dfb92df1a297489f6"
```

Run `pnak fetch`, then build with both flags.

```sh
nimony c -d:release -d:sersirJsonFastScan -d:sersirJsonSimdfony app.nim
```

On amd64 C, [the writer](../src/sersir_json/writer.nim) uses
`scanUntil2OrBelowWith(max256, ...)` for the first scan of a string or
dynamic key of at least 2048 input bytes. The cap allows AVX2 on CPUs that
support it. Shorter strings, subsequent scans after an escape, all reads
and other backends keep FastScan. UTF-8 validation still runs for non-ASCII
input. The option conflicts with `-d:sersirJsonNoSimd`.

Compare with FastScan alone on your actual documents. Frequent escapes,
small fields and Unicode can leave little work for the first scan.
Remove `-d:sersirJsonSimdfony` to return to FastScan alone. The adapter
itself has no required dependency on Simdfony.

## Reproduce the key comparison

`bench/run.sh` builds `bench/strings.nim` twice per release backend (C and native). `-d:sersirJsonOwnedKeys`
disables `nextMatchedField`, retaining the generic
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

[records](../bench/records.nim) exercises short keys, misses, ordered and
reversed wide records, aliases, flattened models, escaping, conditional fields
and large arrays. See [how to run the benchmarks](performance.md).
The opt-in [Twitter benchmark](performance.md#twitterjson) compares an owned
recursive model with a partial read and two output allocation policies.
