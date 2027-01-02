#!/bin/sh
# Pnak must fetch the pinned core from the adapter. Only the opt-in app adds Simdfony.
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
case "$#:${1:-}" in
  0:) ;;
  1:--simdfony)
    simdfony=6baa5ac66c4eba34757ca6512959f88d827751c9
    printf 'requires "https://github.com/gabbhack/simdfony#%s"\n' "$simdfony" >> app.nimble
    ;;
  *) echo "usage: $0 [--simdfony]" >&2; exit 2 ;;
esac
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
if [ "${1:-}" = --simdfony ]; then
  test "$(git -C deps/simdfony rev-parse HEAD)" = "$simdfony"
  cp "$adapter/tests/thotpaths.nim" "$adapter/tests/tscan.nim" \
    "$adapter/tests/tmutations.nim" "$adapter/tests/checkcalls.nim" .
  reject() {
    message=$1
    shift
    if "$compiler" --silentMake check -d:sersirJsonSimdfony "$@" thotpaths.nim > log 2>&1 ||
        ! grep -Fq "$message" log; then
      echo "Expected diagnostic: $message" >&2
      cat log >&2
      exit 1
    fi
  }
  reject "sersirJsonSimdfony requires sersirJsonFastScan"
  reject "sersirJsonSimdfony conflicts with sersirJsonNoSimd" -d:sersirJsonFastScan -d:sersirJsonNoSimd
  set -- -d:sersirJsonFastScan -d:sersirJsonSimdfony
  "$compiler" --silentMake check "$@" thotpaths.nim
  "$compiler" --silentMake c -d:release -r "$@" thotpaths.nim
  "$compiler" --silentMake c -d:release -r "$@" tscan.nim
  "$compiler" --silentMake c -d:release -r "$@" tmutations.nim
fi
cp "$adapter/tests/installed.nim" .
cp "$adapter/bench/counted.nim" .
for backend in ${PNAK_BACKENDS:-c n}; do
  "$compiler" --silentMake "$backend" "$@" -r -d:release -d:nimTypeNames --mm:./counted.nim installed.nim
done
