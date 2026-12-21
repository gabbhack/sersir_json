import sersir/conformance
import sersir_json
import sersir_json/io
import std/[streams, assertions, result]

let wire = """{"ok":true,"text":"A\n","items":[7,null,11],"empty":[]}"""
checkWriter(toJson, wire)
checkReader(fromJson, wire, "[1,", "true false", "[[1,128]]")
checkRoundTrips(toJson, fromJson)
checkNamedReader(fromJson, """{"b":2,"a":1}""", """{"a":1,"a":2}""", """{"a":1}""", """{"a/~":1}""")
checkSkip(fromJson, """{"extra":[{"k":[false,2]},null],"a":1}""")
checkBytesWriter(toJson, "[0,128,255]")
checkBytesReader(fromJson, "[0,128,255]")
checkNumbers(toJson, fromJson)
when not defined(sersirJsonOwnedKeys):
  checkFieldLookup(fromJson, """{"\u0062":2,"a/~":1}""")

# Adapt a stream reader to the same suite with a fresh source for each test.
template readOne(text, T: untyped): untyped = readJson(newStringStream(text), T)
checkReader(readOne, wire, "[1,", "true false", "[[1,128]]")
checkNamedReader(readOne, """{"b":2,"a":1}""", """{"a":1,"a":2}""", """{"a":1}""", """{"a/~":1}""")
checkSkip(readOne, """{"extra":[{"k":[false,2]},null],"a":1}""")

for text in ["[", "[1,", "[1,]", "[1,,2]"]:
  assert fromJson(text, seq[int]).error(default(SerdeError)).kind == invalidSyntax
  assert readOne(text, seq[int]).error(default(SerdeError)).kind == invalidSyntax
assert fromJson("[false]", seq[int]).error(default(SerdeError)).kind == wrongType
assert readOne("[false]", seq[int]).error(default(SerdeError)).kind == wrongType
