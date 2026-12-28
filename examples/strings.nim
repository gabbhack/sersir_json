import std/[assertions, syncio]
import sersir, sersir_json

type Report[Id, Label] {.serde.} = object
  device: Id
  label: Label

let input = """{"device":"outdoor-station-23","label":"20\u00b0C"}"""
try:
  # A view can share plain text and own the decoded bytes of an escaped label.
  let report = fromJsonView(input, Report[TextView, TextView])
  assert report.device.sharesInput
  assert not report.label.sharesInput and $report.label == "20°C"

  # A span needs plain text. Keep the label owned and borrow only the ID.
  let doc = fromJsonBorrowed(input, Report[TextSpan, string])
  assert doc[doc.value.device] == "outdoor-station-23"
  assert doc.value.label == "20°C"
  let wire = toJson(doc)
  assert wire == toJson(report)
  echo wire
except SerdeFailure as failure:
  panic diagnostic(failure).message
