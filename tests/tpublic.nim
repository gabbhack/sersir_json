## The public adapter import must suffice for built-in types and error handling.
import std/assertions
import sersir_json

try:
  let xs = fromJson("[1,2,3]", seq[int])
  try:
    let wire = toJson(xs)
    assert wire == "[1,2,3]"
  except SerdeFailure as failure: panic diagnostic(failure).message
except SerdeFailure as failure: panic diagnostic(failure).message

try:
  let text = fromJsonView("\"abc\"", TextView)
  assert text.chars == "abc" and text.sharesInput
except SerdeFailure as failure: panic diagnostic(failure).message

let wire = "\"test\""
try:
  let doc = fromJsonBorrowed(wire, TextSpan)
  assert doc[doc.value] == "test"
except SerdeFailure as failure: panic diagnostic(failure).message

when declared(JsonWriter) or declared(matchField) or declared(serde) or declared(beginSeq) or
    declared(readJson) or declared(writePlainText) or declared(finishValue) or declared(Opt) or declared(ssWriteFlag):
  {.error: "unexpected export from sersir_json".}

when declared(closed) or declared(Result) or declared(Ok) or declared(Err):
  {.error: "unexpected internal or result export".}
