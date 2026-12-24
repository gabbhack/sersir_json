#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Keep plugin artefacts local to this pair of core/adapter checkouts.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
run() {
  source=$1
  shift
  "${NIMONY:-nimony}" --silentMake --nimcache:"$tmp/cache" "$@" -d:release -d:nimTypeNames --mm:./bench/counted.nim --path:src --path:"${SERSIR:-../sersir}/src" -r "bench/$source.nim"
}
for backend in c n; do
  echo "backend=$backend keys=owned"
  run strings "$backend" -d:sersirJsonOwnedKeys
  echo "backend=$backend keys=slice"
  run strings "$backend"
  run shortstrings "$backend"
  run hotpaths "$backend"
  run records "$backend"
done
