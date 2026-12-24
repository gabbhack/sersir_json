#!/bin/sh
# Install only this adapter; Pnak must fetch the same core as CI on its own.
set -eu
adapter=$(cd "$(dirname "$0")/.." && pwd)
expected=$(git -C "${SERSIR:-$adapter/../sersir}" rev-parse HEAD)
compiler=$(realpath "$(command -v "${NIMONY:-nimony}")")
pnak=$(dirname "$compiler")/pnak
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf 'requires "file://%s"\n' "$adapter" > app.nimble
"$pnak" fetch
actual=$(git -C deps/sersir rev-parse HEAD)
if [ "$actual" != "$expected" ]; then
  echo "Pnak installed Sersir $actual but CI tests $expected" >&2
  exit 1
fi

# No --path overrides: the installed consumer must work with Pnak's paths.
cp "$adapter/tests/installed.nim" .
cp "$adapter/bench/counted.nim" .
"$compiler" --silentMake c -r -d:release -d:nimTypeNames --mm:./counted.nim installed.nim
