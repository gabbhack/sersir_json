# Adapter boundaries

Sersir defines value codecs, errors, derivation, borrowing and sequence traversal.
This package defines the JSON wire representation and transport. No JSON imports
in models. Import `sersir/derive` only at model definition sites.

- [views](../src/sersir_json/views.nim): one UTF-8 scanner for owned, retained
  and borrowed reads. State is local to the call. A known plain field name
  goes directly from an input slice to `sersir/keys.matchField`; aliases map
  to one slot. Escaped names decode first. Unknown names, dynamic table keys
  and fallback `nextField` can require owned strings.
- [framing](../src/sersir_json/framing.nim): shared container grammar and skip
  traversal, included in both readers after scalar operations are defined.
  Unknown values are validated. Skips stop at depth 128. This is **not** a
  general limit on decoded model depth, input bytes or collection length.
- [writer](../src/sersir_json/writer.nim): generic output over a string or
  buffered stream. Escape arbitrary `openArray[char]` directly. Only validated
  plain `TextView` ranges bypass re-escaping. The writer holds the source while
  encoding a borrowed document and checks span bounds.
- [io](../src/sersir_json/io.nim): a separate `std/streams` import. A blocking
  read returning zero means EOF. Short reads are allowed, even inside Unicode
  escapes. One 4096-byte refill buffer and the current scalar token; the scalar
  scanner validates each token. Memory scales with the largest token, nesting,
  current item and caller state, not just the buffer size. A whole `readJson`
  result can of course occupy the entire input size. A single unbounded token
  can do so too. Supply external input budgets as needed.

The writer drains its buffer incrementally. A scalar number can exceed the
4096-byte drain threshold by its formatted length. Underlying stream exceptions
become `ioFailure`. No transactional rollback, automatic flush, asynchronous I/O
or multi-document protocol.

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
