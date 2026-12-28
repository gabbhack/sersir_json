import std/[assertions, streams, syncio]
import sersir_json, sersir_json/io

# A producer supplies one array element per call.
proc nextChannel(channel: var int): int {.raises: SerdeFailure.} =
  inc channel
  result = channel

proc addChannel(total: var int; channel: sink int) {.raises: SerdeFailure.} =
  total += channel

let output = newStringStream()
var channel = 6
var total = 0
try:
  let bytes = writeJsonArray(output, 3, channel, nextChannel)
  assert output.data == "[7,8,9]" and bytes == output.data.len
  let input = newStringStream(output.data)
  let count = readJsonArray(input, int, total, addChannel)
  assert count == 3 and total == 24
  echo output.data, " took ", bytes, " bytes, sum = ", total
except SerdeFailure as failure:
  panic diagnostic(failure).message
