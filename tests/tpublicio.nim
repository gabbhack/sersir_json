## No explicit core, plugin or in-memory adapter import.
import std/[streams, assertions]
import sersir_json/io

proc add(total: var int; n: sink int) {.raises: SerdeFailure.} = total += n
proc next(n: var int): int {.raises: SerdeFailure.} =
  inc n
  result = n

var n = 0
let output = newStringStream()
try:
  let bytes = writeJsonArray(output, 3, n, next)
  assert bytes == 7 and output.data == "[1,2,3]"
except SerdeFailure as failure: panic diagnostic(failure).message

var total = 0
try:
  let count = readJsonArray(newStringStream(output.data), int, total, add)
  assert count == 3 and total == 6
except SerdeFailure as failure: panic diagnostic(failure).message

when declared(closed) or declared(Result) or declared(Ok) or declared(Err):
  {.error: "unexpected internal or result export".}

when declared(io.openSeq) or declared(io.add) or declared(io.addInt) or declared(io.addFloat):
  {.error: "unexpected stream implementation export".}
