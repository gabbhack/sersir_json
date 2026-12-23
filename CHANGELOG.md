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
  error. See the [migration guide](https://github.com/gabbhack/sersir/blob/6e57d4108f51612e12eac086d483b261dfa27037/docs/migration.md).
- Require Protocol 2 at import. Model overloads cannot replace complete
  message calls or stream callback loops. Custom codecs still work.
- Upgrade with the [pinned core](.github/workflows/ci.yml). Wire format,
  storage and borrowing rules are unchanged.

# 0.2 (unreleased)

- Use Sersir 0.2, protocol 1. No changes to JSON wire encodings or ownership.
- Both registration styles skip unknown keys by default. To reject extras,
  use `{.serde(denyUnknownFields).}` or `{.denyUnknownFields.}` on the
  type passed to `deriveSerde` or `deriveDeserialize`.
- Check public imports, strict and permissive models, conformance, documentation
  and borrowed-read allocation counts in CI.
