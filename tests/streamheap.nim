## Run in a separate process with a one MiB recoverable heap. The destination
## has room for the whole message before the producer consumes the free heap.
import std/[streams, strutils]
import sersir, sersir_json, sersir_json/io
from sersir_json/writer import JsonWriter, writeString

type Pressure = object
  held: array[300, string]
  count: int
  payload: string
  called: bool

proc fill(p: var Pressure; reserve: int; capacity = 4096) =
  while p.count < p.held.len and getOccupiedMem() < 1_048_576 - reserve:
    p.held[p.count] = newStringOfCap(capacity)
    if p.held[p.count].isOom: break
    inc p.count
  if p.count == p.held.len: panic "expected capped heap"

proc produce(p: var Pressure): string {.raises: SerdeFailure.} =
  p.called = true
  # Keep enough for the destination but less than a second 8 KiB bin.
  p.fill(16384)
  p.fill(7168, 512)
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

proc largeFloat(called: var bool): float64 {.raises: SerdeFailure.} =
  if threadOutOfMem(): panic "failed before formatting"
  called = true
  result = 1.7976931348623157e308

const expected = "[1.7976931348623157e+308]"

proc checkBaseline() =
  # Verify the exact number without pressure first. On ORC, releasing a
  # shared stream also initializes the collector's root buffer. Do that
  # before capping free space so the probes isolate writer allocations.
  let output = newStringStream()
  var called = false
  try:
    let sent = writeJsonArray(output, 1, called, largeFloat)
    if not called or sent != expected.len or output.data != expected: panic "wrong float JSON"
  except SerdeFailure: panic "unexpected baseline failure"

proc checkFloat() =
  # Leave room for the stream buffer (8192-byte allocation bin), but not
  # the separate formatting scratch. Never commit an OOM marker as digits.
  let output = newStringStream()
  var p = default(Pressure)
  p.fill(16384)
  # Fine-tune the remaining space with small allocations (64-byte bin).
  p.fill(8192 + 48, 32)
  var called, refused = false
  var sent = -1
  try: sent = writeJsonArray(output, 1, called, largeFloat)
  except SerdeFailure as failure:
    if diagnostic(failure).kind != outOfRange: panic "unexpected error"
    refused = true
  p.held[0] = ""
  p.held[1] = ""
  if not called: panic "failed before producer"
  if refused:
    if output.data.len != 0: panic "wrote invalid number"
  elif sent != expected.len or output.data != expected:
    panic "reported success for invalid float JSON"

proc checkReservation() =
  var p = default(Pressure)
  let output = newStringStream()
  let doc = borrowed("7", 7)
  let input = newStringStream("7")
  var numbers = newSeq[int](100)
  for i in 0 ..< numbers.len: numbers[i] = i
  var dest = newStringOfCap(32)
  p.fill(0)
  p.fill(0, 512)
  p.fill(0, 32)
  template refused(call: untyped) =
    try:
      call
      panic "reported success after failed buffer reservation"
    except SerdeFailure as failure:
      if diagnostic(failure).kind != outOfRange: panic "unexpected error"
  refused: discard toJson(numbers)
  refused(toJsonInto(dest, numbers))
  if dest.len != 0: panic "exposed partial JSON"
  refused: discard readJson(input, int)
  refused: discard writeJson(output, 7)
  refused: discard writeJson(output, doc)
  refused: discard writeJsonArray(output, 1, p, produce)
  if p.called or output.data.len != 0: panic "output started without a buffer"

template checkRead(data: string; T: untyped) {.untyped.} =
  block:
    let text = data
    let input = newStringStream(text)
    var p = default(Pressure)
    # Leave room for one refill buffer but no second large allocation.
    p.fill(16384)
    p.fill(8192 + 512, 256)
    try:
      discard readJson(input, T)
      panic "accepted truncated stream token"
    except SerdeFailure as failure:
      if diagnostic(failure).kind != outOfRange: panic "wrong read error"
    try:
      if input.getPosition() != min(text.len, 4096): panic "expected failure during first chunk"
    except: panic "failed to read stream position"

type Row {.serde.} = object
  id: int

type Rejected = object
  text: string

proc serialize(s: var JsonWriter[string]; x: Rejected) {.raises: SerdeFailure.} =
  s.writeString(x.text)
  reject(invalidValue, s.buf)

proc checkSharedBuffer() =
  # The exception keeps the buffer alive, leaving no room for a copy on clear.
  let value = Rejected(text: repeat("a", 400_000))
  var output = ""
  try:
    toJsonInto(output, value)
    panic "expected codec failure"
  except SerdeFailure as failure:
    let error = diagnostic(failure)
    if error.kind != invalidValue or error.message.len != value.text.len + 2: panic "lost codec failure"
    if output.len != 0: panic "exposed failed buffer"

checkBaseline()
checkDrain()
checkFloat()
checkRead(repeat("1", 5000), int)
checkRead("\"" & repeat("a", 5000) & "\"", string)
checkRead("\"" & repeat("a", 1024) & "\\nend\"", string)
checkRead("{\"other\":" & repeat(" ", 4096) & "0,\"id\":1}", Row)
checkReservation()
checkSharedBuffer()
