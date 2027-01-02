import std/assertions
import sersir, sersir_json
from boundarymodel import Reading

type Row {.serde.} = object
  items: seq[Reading]

func address(text {.byref.}: string): uint = cast[uint](addr text.toOpenArray()[0])

var output = newStringOfCap(128)
try:
  let label = "a long \"quoted\" string with a newline\n"
  toJsonInto(output, label)
  assert output == toJson(label)
  let original = address(output)
  toJsonInto(output, Reading(8))
  assert output == "7" and address(output) == original

  let input = """["a long plain string in the source document"]"""
  let doc = fromJsonBorrowed(input, seq[TextSpan])
  toJsonInto(output, doc)
  assert output == input and address(output) == original
  let snapshot = output
  toJsonInto(output, false)
  assert output == "false" and snapshot == input

  output = newStringOfCap(128)
  let reserved = output.capacity
  try:
    toJsonInto(output, Row(items: @[Reading(8), Reading(0)]))
    panic "expected write failure"
  except SerdeFailure as failure:
    let error = diagnostic(failure)
    assert error.kind == invalidValue and error.path == "/items/1"
    assert output.len == 0 and output.capacity == reserved
  try:
    toJsonInto(output, sersir.borrowed(input, Reading(0)))
    panic "expected borrowed write failure"
  except SerdeFailure as failure:
    assert diagnostic(failure).kind == invalidValue
    assert output.len == 0 and output.capacity == reserved
  toJsonInto(output, label)
  assert output == toJson(label)
except SerdeFailure as failure: panic diagnostic(failure).message
