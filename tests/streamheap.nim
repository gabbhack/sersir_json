## Run in a separate process with a one MiB recoverable heap. The destination
## has room for the whole message before the producer consumes the free heap.
import std/[streams, strutils]
import sersir, sersir_json/io

type Pressure = object
  held: array[300, string]
  count: int
  payload: string
  called: bool

proc fill(p: var Pressure; reserve: int) =
  while p.count < p.held.len and getOccupiedMem() < 1_048_576 - reserve:
    p.held[p.count] = newStringOfCap(4096)
    if p.held[p.count].isOom: break
    inc p.count
  if p.count == p.held.len: panic "expected capped heap"

proc produce(p: var Pressure): string {.raises: SerdeFailure.} =
  p.called = true
  p.fill(8192)
  if threadOutOfMem(): panic "failed before drain"
  result = p.payload

proc checkDrain() =
  var p = Pressure(payload: repeat("a", 4092))
  let output = newStringStream(newStringOfCap(4096))
  var sent = 0
  try: sent = writeJsonArray(output, 1, p, produce)
  except SerdeFailure: panic "unexpected write failure"
  if threadOutOfMem(): panic "drain allocated a temporary string"
  p.held[0] = ""
  p.held[1] = ""
  if sent != 4096 or output.data != "[\"" & p.payload & "\"]": panic "wrong chunk"

proc checkReservation() =
  var p = default(Pressure)
  let output = newStringStream()
  let doc = borrowed("7", 7)
  p.fill(0)
  template refused(call: int) =
    try:
      discard call
      panic "reported success after failed buffer reservation"
    except SerdeFailure as failure:
      if diagnostic(failure).kind != outOfRange: panic "unexpected error"
  refused(writeJson(output, 7))
  refused(writeJson(output, doc))
  refused(writeJsonArray(output, 1, p, produce))
  if p.called or output.data.len != 0: panic "output started without a buffer"

checkDrain()
checkReservation()
