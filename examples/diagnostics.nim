import std/[assertions, syncio]
import sersir, sersir_json

type Reading {.deserialize.} = object
  label: string

# The euro sign is one character and three UTF-8 bytes after decoding.
let input = """[{"label":"OK"},{"label":"EUR\u20ac"}]"""
let limits = DecodeLimits(maxInputBytes: 256, maxStringBytes: 5)
try:
  discard fromJson(input, seq[Reading], limits)
  panic "expected a string limit error"
except SerdeFailure as failure:
  let error = diagnostic(failure)
  assert error.kind == outOfRange and error.path == "/1/label"
  echo error.path, " exceeds the ", limits.maxStringBytes, "-byte limit"
