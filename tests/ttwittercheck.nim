## Offline regression tests for the independent checker; no corpus or timer.
import ../bench/checktwitter
proc check(ok: bool) =
  if not ok: panic "Twitter checker failed"

var expected, actual: string = ""
for invalid in ["[1,2,]", "{\"id\":01}", "{\"id\":1,}", "[] // comment", "{}/*tail*/", "[/*x*/1]",
    "\"raw\nline\"", "\"\x00\"", "\"\\x20\"", "\"\\u00fg\"", "\"\xc0\x80\"", "[+1]", "[.1]", "1.", "1e-",
    "-01", "-", "NaN", "true false", "\vnull", "{id:1}", "[1 2]", "[", "", "{\"a\" 1}"]:
  check not document(invalid, actual)
check document(" \t[null,true,false,-0.5E+2,{},[],\"\\n\\t\\/\\u0410\"]\r\n", actual)
check document("""{"id":505874924095815681,"a":[1,2]}""", expected)
check document("""{"a":[1,2],"id":505874924095815681}""", actual) and expected == actual
check document("""{"a":[2,1],"id":505874924095815681}""", actual) and expected != actual
check document("""{"a":[1,2],"id":505874924095815680}""", actual) and expected != actual
