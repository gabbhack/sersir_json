# 0.2 (unreleased)

- Use Sersir 0.2, protocol 1. No changes to JSON wire encodings or ownership.
- Both registration styles skip unknown keys by default. To reject extras,
  use `{.serde(denyUnknownFields).}` or `{.denyUnknownFields.}` on the
  type passed to `deriveSerde` or `deriveDeserialize`.
- Check public imports, strict and permissive models, conformance, documentation
  and borrowed-read allocation counts in CI.
