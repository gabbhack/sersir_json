#!/bin/sh
# Opt in to the external corpus. Pass a local path to run entirely offline.
set -eu
if [ "$#" -gt 1 ]; then echo "usage: $0 [twitter.json]" >&2; exit 2; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [ "$#" -eq 0 ]; then
  ref=db20beb3464565ef4a7382d54e3f1498d14406c4
  curl -fsSL "https://raw.githubusercontent.com/simdjson/simdjson/$ref/jsonexamples/twitter.json" -o "$tmp/input.json"
else
  cp -- "$1" "$tmp/input.json"
fi
cd "$(dirname "$0")/.."
sha=30721e496a8d73cfc50658923c34eb2c0fbe15ee6835005e43ee624d8dedf200
(cd "$tmp" && echo "$sha  input.json" | sha256sum -c -)
for backend in c n; do
  echo "backend=$backend"
  "${NIMONY:-nimony}" --silentMake "$backend" --nimcache:"$tmp/cache-$backend" -o:"$tmp/twitter-$backend" \
    -d:release -d:nimTypeNames --mm:./bench/counted.nim --path:src --path:"${SERSIR:-../sersir}/src" bench/twitter.nim
  "$tmp/twitter-$backend" "$tmp/input.json" "$tmp/$backend.json"
done
cmp "$tmp/c.json" "$tmp/n.json"
python3 - "$tmp/input.json" "$tmp/c.json" <<'PY'
import json, sys
with open(sys.argv[1], 'rb') as src, open(sys.argv[2], 'rb') as dst:
    if json.load(src) != json.load(dst):
        sys.exit('Twitter output differs from input')
PY
