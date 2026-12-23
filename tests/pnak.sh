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

# Use only nimony.paths from Pnak. The fixture requires the planned API and
# checks that skipping eight long unknown keys makes no heap allocations.
bench="deps/${adapter##*/}/bench"
cp "$bench/records.nim" "$bench/measure.nim" "$bench/counted.nim" .
"$compiler" --silentMake c -r -d:release -d:nimTypeNames --mm:./counted.nim records.nim
