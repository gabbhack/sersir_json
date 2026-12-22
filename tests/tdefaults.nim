## Defaults in the caller must not initialize the adapter's state.
import std/[assertions, opt, result, streams]
import sersir, sersir_json, sersir_json/io

func default(t: typedesc[int]): int = 1
template default(t: typedesc[bool]): bool = true
func default(t: typedesc[string]): string = "prefix"

assert fromJson("42", int).get(-1) == 42
assert fromJsonView("42", int).get(-1) == 42
case fromJsonBorrowed("42", int)
of Ok(doc): assert doc.value == 42
of Err(e): assert false, e.message

let text = "\"ok\""
assert fromJson(text, TextSpan).error(default(SerdeError)).kind == unsupportedValue
assert fromJsonView(text, TextSpan).error(default(SerdeError)).kind == unsupportedValue
case fromJsonBorrowed(text, TextSpan)
of Ok(doc):
  assert doc[doc.value] == "ok"
  let stream = newStringStream()
  assert writeJson(stream, doc).get(-1) == text.len and stream.data == text
of Err(e): assert false, e.message

let stream = newStringStream()
assert writeJson(stream, 42).get(-1) == 2 and stream.data == "42"
assert readJson(newStringStream("42"), int).get(-1) == 42
assert toJson(none[int]()).get("") == "null"
