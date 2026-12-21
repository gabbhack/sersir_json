## The public adapter import must suffice for built-in types and result cases.
import std/assertions
import sersir_json

case fromJson("[1,2,3]", seq[int])
of Ok(xs):
  case toJson(xs)
  of Ok(wire): assert wire == "[1,2,3]"
  of Err(e): assert false, e.message
of Err(e): assert false, e.message

case fromJsonView("\"abc\"", TextView)
of Ok(text): assert text.chars == "abc" and text.sharesInput
of Err(e): assert false, e.message

let wire = "\"test\""
case fromJsonBorrowed(wire, TextSpan)
of Ok(doc): assert doc[doc.value] == "test"
of Err(e): assert false, e.message

when declared(JsonWriter) or declared(matchField) or declared(serde) or declared(beginSeq) or
    declared(readJson) or declared(writePlainText) or declared(Opt) or declared(ssWriteFlag):
  {.error: "unexpected export from sersir_json".}
