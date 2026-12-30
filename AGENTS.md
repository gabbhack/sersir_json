# Sersir JSON

Use the Sersir revision in `sersir_json.nimble` and its pinned Nimony toolchain. Keep the core SHA in [CI](.github/workflows/ci.yml) aligned with the manifest.

- Share grammar in `src/sersir_json/framing.nim`. Keep in-memory and stream readers consistent on error kinds, paths and budgets, including skipped values.
- Test malformed input and valid boundaries in `tests/t*.nim`. Use the split-stream helpers in `tests/tlexer.nim` for token changes. Compare against fixed JSON, even when a round trip succeeds.
- Keep borrowed slices within their source lifetime. Never hold a stream slice across refills. Update guides and runnable examples for public changes. Write in English.

## Verify

From the adapter root with the pinned core in `../sersir` and `NIMONY` set to the compiler path, run

```sh
export SERSIR="$(cd ../sersir && pwd)"
tests/check.sh --check-only
"$SERSIR/tools/ci.sh" test .
```

The full suite covers C and native, debug and release, examples, formatting and benchmark compilation. For packaging changes, commit locally before running [the Pnak install test](CONTRIBUTING.md). Report skipped checks.
