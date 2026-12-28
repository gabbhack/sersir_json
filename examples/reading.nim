import std/[assertions, syncio]
import sersir, sersir_json

type Reading {.serde.} = object
  channel {.aliases("sensor").}: uint16
  delta: int16
  label: string

# Accept an older producer's field name. Always write the current spelling.
let input = """{"sensor":7,"label":"OK","delta":-2}"""
try:
  let row = fromJson(input, Reading)
  let wire = toJson(row)
  assert wire == """{"channel":7,"delta":-2,"label":"OK"}"""
  let copy = fromJson(wire, Reading)
  assert copy.channel == 7 and copy.delta == -2 and copy.label == "OK"
  echo wire
except SerdeFailure as failure:
  panic diagnostic(failure).message
