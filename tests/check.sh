#!/bin/sh
# Run from any directory. Point NIMONY at a specific compiler if needed.
set -eu
cd "$(dirname "$0")/.."
compiler=${NIMONY:-nimony}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
run() { "$compiler" --silentMake --path:"$PWD/src" --path:"${SERSIR:-../sersir}/src" --nimcache:"$tmp/cache" "$@"; }
case ${1:-} in
  --check-only|'') ;;
  *) echo "usage: $0 [--check-only]" >&2; exit 2 ;;
esac
for test in tests/t*.nim; do
  echo "$test"
  run check "$test"
  if [ "${1:-}" = --check-only ]; then continue; fi
  for backend in c n; do
    run "$backend" -r "$test"
    run "$backend" -d:release -r "$test"
  done
done

# Fail only for the expected diagnostic, not for missing imports or a crash.
reject() {
  file="$tmp/$1.nim"
  cat > "$file"
  if run check "$file" > "$tmp/log" 2>&1 || ! grep -Fq "$2" "$tmp/log"; then
    echo "Expected diagnostic for $1: $2" >&2
    cat "$tmp/log" >&2
    exit 1
  fi
  echo "rejected $1"
}
reject escapeView "borrow of 'local' escapes the proc" <<'NIM'
import sersir_json
import sersir
func dangling(): openArray[char] =
  let local = textView("hi")
  result = local.chars
discard dangling()
NIM
reject modifyView 'cannot mutate bytes' <<'NIM'
import sersir_json
import sersir
proc mutate(v: TextView) =
  var bytes = v.chars
  bytes[0] = 'x'
mutate(textView("test"))
NIM
reject escapeDocument "borrow of 'local' escapes the proc" <<'NIM'
import sersir_json
import sersir
proc parse(): Result[Borrowed[TextSpan, char], SerdeError] =
  var local = "\"test\""
  result = fromJsonBorrowed(local, TextSpan)
discard parse()
NIM
reject changeDocument "'text' is borrowed and cannot be mutated" <<'NIM'
import sersir_json
import sersir
proc change() =
  var text = "\"test\""
  case fromJsonBorrowed(text, TextSpan)
  of Ok(doc):
    text.add ' '
    discard doc[doc.value]
  else: discard
change()
NIM
reject changeSpan 'cannot mutate chars' <<'NIM'
import sersir_json
import sersir
proc change() =
  let text = "\"test\""
  case fromJsonBorrowed(text, TextSpan)
  of Ok(doc):
    var chars = doc[doc.value]
    chars[0] = 'q'
  else: discard
change()
NIM
reject escapeSpan "borrow of 'doc' escapes its scope" <<'NIM'
import sersir_json
import sersir
proc parse(): openArray[char] =
  let text = "\"test\""
  case fromJsonBorrowed(text, TextSpan)
  of Ok(doc): result = doc[doc.value]
  else: panic "invalid"
discard parse()
NIM
reject escapeString "borrow of 'text' escapes the proc" <<'NIM'
import sersir_json
import sersir
proc parse(): openArray[char] {.raises: SerdeFailure.} =
  var text = "\"test\""
  result = borrowJsonString(text)
NIM
reject changeString 'cannot mutate alias' <<'NIM'
import sersir_json
import sersir
proc change() {.raises: SerdeFailure.} =
  var text = "\"test\""
  var alias = borrowJsonString(text)
  alias[0] = 'x'
NIM
reject escapeCallback "borrow of 'token' escapes the proc" <<'NIM'
import sersir_json
import sersir
proc leak(text: openArray[char]): openArray[char] {.raises: SerdeFailure.} = text
type Bad = distinct int
proc deserialize*[D: Deserializer](d: var D; t: typedesc[Bad]): Bad {.untyped, raises: SerdeFailure.} =
  result = Bad(d.readChars(leak).len)
discard fromJsonView("\"x\"", Bad)
NIM
reject rawField 'cannot deserialize openArray; use string or TextSpan' <<'NIM'
import sersir_json
import sersir
type Entry {.serde.} = object
  name: openArray[char]
let s = """{"name":"hello"}"""
discard fromJsonBorrowed(s, Entry)
NIM
