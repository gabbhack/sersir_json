#!/bin/sh
# Install only this adapter; Pnak must fetch the same core as CI on its own.
set -eu
adapter=$(cd "$(dirname "$0")/.." && pwd)
expected=$(git -C "${SERSIR:-$adapter/../sersir}" rev-parse HEAD)
compiler=$(realpath "$(command -v "${NIMONY:-nimony}")")
pnak=$(dirname "$compiler")/pnak
spec=${PNAK_ADAPTER_SPEC:-"file://$adapter"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf 'requires "%s"\n' "$spec" > app.nimble
if [ -n "${PNAK_GIT_CONFIG:-}" ]; then
  GIT_CONFIG_GLOBAL="$PNAK_GIT_CONFIG" "$pnak" fetch
else
  "$pnak" fetch
fi
actual=$(git -C deps/sersir rev-parse HEAD)
if [ "$actual" != "$expected" ]; then
  echo "Pnak installed Sersir mismatch: expected=$expected actual=$actual" >&2
  exit 1
fi

# No --path overrides: the installed consumer must work with Pnak's paths.
cp "$adapter/tests/installed.nim" .
cp "$adapter/bench/counted.nim" .
for backend in ${PNAK_BACKENDS:-c n}; do
  "$compiler" --silentMake "$backend" -r -d:release -d:nimTypeNames --mm:./counted.nim installed.nim
done
