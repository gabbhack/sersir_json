## No explicit core, plugin or in-memory adapter import.
import std/[streams, assertions]
import sersir_json/io

proc add(total: var int; n: sink int) {.raises: SerdeFailure.} = total += n
proc next(n: var int): int {.raises: SerdeFailure.} =
  inc n
  result = n

var n = 0
let output = newStringStream()
case writeJsonArray(output, 3, n, next)
of Ok(bytes): assert bytes == 7 and output.data == "[1,2,3]"
of Err(e): assert false, e.message

var total = 0
case readJsonArray(newStringStream(output.data), int, total, add)
of Ok(count): assert count == 3 and total == 6
of Err(e): assert false, e.message
