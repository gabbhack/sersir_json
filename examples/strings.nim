import sersir, sersir_json
import std/[assertions, syncio]

type Product[Code, Name] {.serde.} = object
  sku: Code
  name: Name

let input = """{"sku":"L-42","name":"Desk\u0020lamp"}"""
try:
  # A plain view shares the input. The escaped name needs decoded storage.
  let product = fromJsonView(input, Product[TextView, TextView])
  assert product.sku.sharesInput
  assert not product.name.sharesInput and $product.name == "Desk lamp"

  # Borrow only the plain product code and own the decoded name.
  let doc = fromJsonBorrowed(input, Product[TextSpan, string])
  assert doc[doc.value.sku] == "L-42"
  assert doc.value.name == "Desk lamp"
  let json = toJson(doc)
  assert json == toJson(product)
  echo json
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.kind, " at ", e.path, " ", e.message
