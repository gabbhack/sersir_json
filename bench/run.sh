#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
run() {
  source=$1
  shift
  "${NIMONY:-nimony}" --silentMake "$@" -d:release -d:nimTypeNames --mm:./bench/counted.nim --path:src --path:"${SERSIR:-../sersir}/src" -r "bench/$source.nim"
}
for backend in c n; do
  echo "backend=$backend keys=owned"
  run strings "$backend" -d:sersirJsonOwnedKeys
  echo "backend=$backend keys=slice"
  run strings "$backend"
  run hotpaths "$backend"
done
