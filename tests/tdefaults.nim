## Defaults in the caller must not initialize the adapter's state.
import checkcalls
import std/[assertions, opt, streams]
import sersir, sersir_json, sersir_json/io

func default(t: typedesc[int]): int = 1
template default(t: typedesc[bool]): bool = true
func default(t: typedesc[string]): string = "prefix"

assert must(fromJson("42", int)) == 42
assert must(fromJsonView("42", int)) == 42
try:
  let doc = fromJsonBorrowed("42", int)
  assert doc.value == 42
except SerdeFailure as failure: panic diagnostic(failure).message

let text = "\"ok\""
assert rejected(fromJson(text, TextSpan)).kind == unsupportedValue
assert rejected(fromJsonView(text, TextSpan)).kind == unsupportedValue
try:
  let doc = fromJsonBorrowed(text, TextSpan)
  assert doc[doc.value] == "ok"
  let stream = newStringStream()
  assert must(writeJson(stream, doc)) == text.len and stream.data == text
except SerdeFailure as failure: panic diagnostic(failure).message

let stream = newStringStream()
assert must(writeJson(stream, 42)) == 2 and stream.data == "42"
assert must(readJson(newStringStream("42"), int)) == 42
assert must(toJson(none[int]())) == "null"
