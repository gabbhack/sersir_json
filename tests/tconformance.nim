import checkcalls
import sersir/conformance
import sersir_json
import sersir_json/io
import std/[streams, assertions]

let wire = """{"ok":true,"text":"A\n","items":[7,null,11],"empty":[]}"""
checkWriter(toJson, wire)
checkReader(fromJson, wire, "[1,", "true false", "[[1,128]]")
checkRoundTrips(toJson, fromJson)
checkNamedReader(fromJson, """{"b":2,"a":1}""", """{"a":1,"a":2}""", """{"a":1}""", """{"a/~":1}""")
checkSkip(fromJson, """{"extra":[{"k":[false,2]},null],"a":1}""")
checkBytesWriter(toJson, "[0,128,255]")
checkBytesReader(fromJson, "[0,128,255]")
checkNumbers(toJson, fromJson)
checkKindReader(fromJson, "null", "true", "42", "\"hi\"", "[1]", """{"a":"x"}""", "")
checkKindSkip(fromJson, "[1]")
when not defined(sersirJsonOwnedKeys):
  checkFieldLookup(fromJson, """{"\u0062":2,"a/~":1}""")
  checkFieldSkip(fromJson, """{"extra":[{"k":[false,2]},null],"a":1}""")

# Adapt a stream reader to the same suite with a fresh source for each test.
template readOne(text, T: untyped): untyped = readJson(newStringStream(text), T)
checkReader(readOne, wire, "[1,", "true false", "[[1,128]]")
checkNamedReader(readOne, """{"b":2,"a":1}""", """{"a":1,"a":2}""", """{"a":1}""", """{"a/~":1}""")
checkSkip(readOne, """{"extra":[{"k":[false,2]},null],"a":1}""")
checkKindReader(readOne, "null", "true", "42", "\"hi\"", "[1]", """{"a":"x"}""", "")
checkKindSkip(readOne, "[1]")
when not defined(sersirJsonOwnedKeys):
  checkFieldLookup(readOne, """{"\u0062":2,"a/~":1}""")
  checkFieldSkip(readOne, """{"extra":[{"k":[false,2]},null],"a":1}""")

for text in ["[", "[1,", "[1,]", "[1,,2]"]:
  assert rejected(fromJson(text, seq[int])).kind == invalidSyntax
  assert rejected(readOne(text, seq[int])).kind == invalidSyntax
assert rejected(fromJson("[false]", seq[int])).kind == wrongType
assert rejected(readOne("[false]", seq[int])).kind == wrongType
