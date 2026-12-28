import sersir, sersir_json/io
import std/[assertions, streams, syncio]

type ShippingLabel {.serde.} = object
  orderId: int

proc nextLabel(orderId: var int): ShippingLabel {.raises: SerdeFailure.} =
  result = ShippingLabel(orderId: orderId)
  inc orderId

proc remember(lastId: var int; label: sink ShippingLabel) {.raises: SerdeFailure.} =
  lastId = label.orderId

let output = newStringStream()
var nextId = 731
var lastId = 0

try:
  let sent = writeJsonArray(output, 3, nextId, nextLabel)
  assert sent == output.data.len
  assert output.data == """[{"orderId":731},{"orderId":732},{"orderId":733}]"""

  let stream = newStringStream(output.data)
  let count = readJsonArray(stream, ShippingLabel, lastId, remember)
  assert count == 3 and lastId == 733
  echo output.data
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.kind, " at ", e.path, " ", e.message
