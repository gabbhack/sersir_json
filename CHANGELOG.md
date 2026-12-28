# 1.0.0-rc.1 · Protocol 4

- Add [the JSON guide](docs/guide.md), [llms.txt](llms.txt) and
  [runnable examples](examples/README.md) for aliases, text lifetimes,
  blocking streams and diagnostics.
- Report a string budget overrun before a later malformed terminator in
  both buffer and stream readers. Reject incomplete writes and use ordinary
  key decoding for hints outside the permitted ASCII alphabet.

- Require Sersir Protocol 4 (`NamedLayout`, `NamedField`, single `nextMatchedField`).
  Upgrade the core and adapter together.
- Equalize buffer (`ViewReader`) and streaming (`io.Reader`) JSON lexers on token
  boundaries, malformed numbers/escapes, container delimiters, document completion,
  skipping and budgets across arbitrary chunk splits.
- Implement `KindReader.peekKind` across both buffer and streaming readers with
  zero-lookahead-overread and idempotent whitespace skipping.
- Eliminate silent-skip key allocations on both `Row` and `Empty` records (including
  escaped unknown keys on `Empty` and streaming skips) and support independent
  `-d:sersirNo*` benchmark switches.
- Update standalone Pnak verification (`tests/pnak.sh`, `tests/installed.nim`) with
  explicit `expected`/`actual` core SHA checks.

# Historical pre-1.0 · Protocol 3 (superseded)

- Require Sersir Protocol 3. Upgrade the core and adapter together. Live
  cursors and writers are move-only. The wire representation is unchanged.
- Use checked block scanning by default and opt into raw loads with
  `-d:sersirJsonFastScan`. Use slices for quoting and stream buffers for I/O.

- Use optional schema plans for key matching, ordinary unknown-field skips
  and prequoted field names. Add bounded SSE2 scanning on amd64 C, with a
  portable fallback. See [measurements](bench/performance.md).

- Speed up JSON text scanning, field matching, numeric reads and quoting.
  Stream readers borrow contiguous tokens and stream writers drain fixed-size
  blocks. Add release benchmarks and boundary tests for both backends.

# Historical 1.0.0-rc · Protocol 2 (superseded)

- Add an MIT license and a Pnak manifest that pulls in Sersir.

# 0.6 (unreleased) · Buffer reuse

- Add `toJsonInto` for repeated writes to one buffer, including complete
  borrowed documents. A failed write leaves the destination empty.
- Reuse scalar storage across stream reads. Plain text can be read through
  a callback for the duration of one token.

# 0.5 (unreleased) · Decode limits

- Accept `DecodeLimits` for owned, retained, borrowed and stream reads.
  One budget covers field names, decoded text, container counts, total
  entries and input bytes, including skipped values.
- Apply the 128-container ceiling to the whole message. This also covers
  typed input and changes excess skipped depth to `outOfRange`. Update
  the core checkout with this adapter. Protocol 2 and wire bytes are unchanged.

# 0.4c (unreleased) · Record layouts

- Verify core `transparent` and `flatten` with independent wire fixtures,
  malformed input, diagnostic paths and zero-copy spans. No adapter API or
  protocol change.
- Test recursive transparent options in owned, retained, borrowed and
  streaming JSON.
  Accept null and reject a non-null token with `unsupportedValue`, even
  with unrelated `consumesPresence` overloads in scope.
- Cover inherited recursive wrappers and flattened value records with
  `ref object` bases.

# 0.4b (unreleased) · Protocol 2

- **Breaking:** `fromJson`, `fromJsonView`, `fromJsonBorrowed`, `toJson` and all
  `sersir_json/io` calls return values directly and raise `SerdeFailure`.
  No `Result`, `Ok` or `Err` exports. Use `diagnostic(failure)` for an owned
  error.
- Require Protocol 2 at import. Model overloads cannot replace complete
  message calls or stream callback loops. Custom codecs still work.
- Wire format, storage and borrowing rules are unchanged.

# 0.2 (unreleased)

- Use Sersir 0.2, protocol 1. No changes to JSON wire encodings or ownership.
- Both registration styles skip unknown keys by default. To reject extras,
  use `{.serde(denyUnknownFields).}` or `{.denyUnknownFields.}` on the
  type passed to `deriveSerde` or `deriveDeserialize`.
- Check public imports, strict and permissive models, conformance, documentation
  and borrowed-read allocation counts in CI.
