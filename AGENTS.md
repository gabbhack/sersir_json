# Sersir JSON

This Nimony adapter reads and writes UTF-8 JSON for Sersir models.
`src/sersir_json.nim` exposes the in-memory API. Under `src/sersir_json/`,
`views.nim` handles in-memory reads, `io.nim` handles streams and
`writer.nim` encodes values.

Use the Sersir revision in `sersir_json.nimble` and its pinned Nimony toolchain. Keep the core SHA in [CI](.github/workflows/ci.yml) aligned with the manifest.

- Share grammar in `src/sersir_json/framing.nim`. Keep in-memory and stream readers consistent on error kinds, paths and budgets, including skipped values.
- Test malformed input and valid boundaries in `tests/t*.nim`. Use the split-stream helpers in `tests/tlexer.nim` for token changes. Compare against fixed JSON, even when a round trip succeeds.
- Keep borrowed slices within their source lifetime. Never hold a stream slice across refills. Update guides and runnable examples for public changes. Write in English.

## Verify

Run from the adapter root with the pinned core in `../sersir` and `NIMONY` set to the compiler path.

```sh
export SERSIR="$(cd ../sersir && pwd)"
tests/check.sh --check-only  # Quick check
"$SERSIR/tools/ci.sh" test .  # Full suite
```

The full suite covers C and native, debug and release, examples, formatting and benchmark checks. For packaging changes, commit locally before running [the Pnak install test](CONTRIBUTING.md). Report skipped checks.

## Release

1. Bump `version` in `sersir_json.nimble`. Update `README.md` and `CHANGELOG.md`. Pin the same frozen Sersir SHA in the manifest, `.github/workflows/ci.yml` and any pinned documentation links.
2. Run `tests/pnak.sh` on the committed adapter with the pinned core checked out locally and available on GitHub. Follow **Release verification** in the core repository’s `CONTRIBUTING.md`. Confirm that `SERSIR_JSON_SHA` in the verified candidate manifest matches this adapter commit.
3. Create a new `v<version>` tag on the verified commit, push it and publish a GitHub Release from that tag. Publish all four Sersir packages together with their changelogs. Mark release candidates as prereleases.
