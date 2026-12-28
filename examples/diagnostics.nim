import sersir, sersir_json
import std/[assertions, syncio]

type PriceTag {.deserialize.} = object
  label: string

# Decoding the euro sign takes the second label past the five-byte limit.
let input = """[{"label":"EUR"},{"label":"EUR\u20ac"}]"""
let limits = DecodeLimits(maxInputBytes: 256, maxStringBytes: 5)

try:
  discard fromJson(input, seq[PriceTag], limits = limits)
  panic "expected a string limit error"
except SerdeFailure as failure:
  let e = diagnostic(failure)
  assert e.kind == outOfRange and e.path == "/1/label"
  echo e.kind, " at ", e.path
