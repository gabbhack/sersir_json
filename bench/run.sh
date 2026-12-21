#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
run() {
  "${NIMONY:-nimony}" --silentMake "$@" -d:release -d:nimTypeNames --mm:./bench/counted.nim --path:src --path:"${SERSIR:-../sersir}/src" -r bench/strings.nim
}
for backend in c n; do
  echo "backend=$backend keys=owned"
  run "$backend" -d:sersirJsonOwnedKeys
  echo "backend=$backend keys=slice"
  run "$backend"
done
