# Contributing to Sersir JSON

Use Nimony 0.6.5 at `e5cbbd77` and Nim 2.4.4 `nimpretty` on Linux x86-64.
Add a regression test for behavior changes. Each [example](examples/README.md)
and every `nim` code block in the docs runs on C and native.

## Verify

Check out the [pinned core](.github/workflows/ci.yml)
beside this repository and run from the adapter root:

```sh
export SERSIR=../sersir NIMONY=../nimony/bin/nimony
"$SERSIR/tools/ci.sh" test .
"$SERSIR/tools/ci.sh" bench .  # manual only, on a stable host
tests/pnak.sh
```

`tests/pnak.sh` installs the adapter at the local Git `HEAD` in a fresh
project. It fetches Sersir from GitHub, checks its revision against the
core checkout and verifies a standalone record reader and writer using only
Pnak's paths. The test checks that skipping long unknown keys does not allocate.
