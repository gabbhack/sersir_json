## S13 A35/A87 JSON benchmark matrix:
## Row & Empty x 0/8 unknown keys x 6/64 bytes (buffer & stream),
## plus widths 2/5/16/64 (forward, reversed, random) and writeStaticField isolation.
import std/[algorithm, monotimes, streams, strutils, syncio]
import sersir, sersir_json, sersir_json/io

type
  Empty {.serde.} = object
  Row {.serde.} = object
    id: int
    ok: bool
  Row5 {.serde.} = object
    alpha, beta, gamma, delta, epsilon: int
  Row16 {.serde.} = object
    f00, f01, f02, f03, f04, f05, f06, f07: int
    f08, f09, f10, f11, f12, f13, f14, f15: int
  Row64 {.serde.} = object
    f00, f01, f02, f03, f04, f05, f06, f07: int
    f08, f09, f10, f11, f12, f13, f14, f15: int
    f16, f17, f18, f19, f20, f21, f22, f23: int
    f24, f25, f26, f27, f28, f29, f30, f31: int
    f32, f33, f34, f35, f36, f37, f38, f39: int
    f40, f41, f42, f43, f44, f45, f46, f47: int
    f48, f49, f50, f51, f52, f53, f54, f55: int
    f56, f57, f58, f59, f60, f61, f62, f63: int

var
  wire {.threadvar.}: string
  output {.threadvar.}: string
  rowVal {.threadvar.}: Row
  row16Val {.threadvar.}: Row16
  row64Val {.threadvar.}: Row64

type
  ReusableStream = ref object of StreamObj
    pos: int

proc reuseRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  let src: nil ReusableStream = ReusableStream(s)
  if src == nil: raise IOError
  if src.pos >= wire.len: return 0
  let n = min(part.b - part.a + 1, wire.len - src.pos)
  for i in 0 ..< n: buffer[part.a + i] = wire[src.pos + i]
  src.pos += n
  result = n

var streamObj {.threadvar.}: nil ReusableStream

proc measureSpread(label: string; iterations: int; run: proc (): int; noAlloc = false) =
  let expected = run()
  var times = default(array[7, int64])
  var totalAllocs = 0
  var sum = 0
  for sample in 0 ..< times.len:
    let before = allocations()
    let start = getMonoTime().ticks
    for i in 0 ..< iterations: sum += run()
    times[sample] = (getMonoTime().ticks - start) div int64(iterations)
    totalAllocs += allocations() - before
  if sum != expected * iterations * times.len: panic "unstable benchmark: " & label
  times.sort()
  let ops = iterations * times.len
  echo label, "\tmedian=", times[3], "\tmin=", times[0], "\tmax=", times[6],
    "\tallocs=", totalAllocs, "\tops=", ops, "\tchecksum=", sum
  if noAlloc and totalAllocs != 0: panic "unexpected allocations in " & label & ": " & $totalAllocs

template op(name, body: untyped) {.untyped.} =
  proc name(): int =
    try: result = body
    except SerdeFailure as failure: panic diagnostic(failure).message

op(readEmpty, (discard fromJson(wire, Empty); 1))
op(streamEmpty, (if streamObj == nil: panic "nil stream"; streamObj.pos = 0; discard readJson(streamObj, Empty); 1))
op(readRow, fromJson(wire, Row).id)
op(streamRow, (if streamObj == nil: panic "nil stream"; streamObj.pos = 0; readJson(streamObj, Row).id))
op(readRow5, fromJson(wire, Row5).epsilon)
op(readRow16, fromJson(wire, Row16).f15)
op(readRow64, fromJson(wire, Row64).f63)
op(writeRow, (toJsonInto(output, rowVal); output.len))
op(writeRow16, (toJsonInto(output, row16Val); output.len))
op(writeRow64, (toJsonInto(output, row64Val); output.len))

proc unknownKey(keyLen, idx: int): string =
  if keyLen == 6: "ukey_" & $idx
  else: repeat("u", 62) & "_" & $idx

proc buildWithUnknowns(includeRow: bool; count, keyLen: int; escaped = false): string =
  result = "{"
  for i in 0 ..< count:
    if i != 0: result.add ','
    let k = unknownKey(keyLen, i)
    if escaped: result.add "\"\\u0075" & k[1 .. ^1] & "\":[1]"
    else: result.add "\"" & k & "\":[1]"
  if includeRow:
    if count != 0: result.add ','
    result.add "\"id\":42,\"ok\":true"
  result.add '}'

proc permute(n: int): seq[int] =
  result = @[]
  var cur = (n * 7 + 3) mod n
  var used = newSeq[bool](n)
  for step in 0 ..< n:
    while used[cur]: cur = (cur + 1) mod n
    used[cur] = true
    result.add cur
    cur = (cur + 13) mod n

proc run() {.raises: SerdeFailure.} =
  streamObj = ReusableStream(pos: 0, readDataStrImpl: reuseRead)
  const earlySkip = not defined(sersirNoMatchedFields) and not defined(sersirNoEarlySkip) and
    not defined(sersirJsonOwnedKeys)

  # A35 matrix: Row & Empty x 0/8 x 6/64 bytes
  for count in [0, 8]:
    for keyLen in [6, 64]:
      if count == 0 and keyLen == 64: continue
      let tag = if count == 0: "0" else: "8x" & $keyLen
      wire = buildWithUnknowns(true, count, keyLen)
      measureSpread("json/Row/" & tag, 4000, readRow, noAlloc = earlySkip or count == 0)
      measureSpread("json-stream/Row/" & tag, 2000, streamRow)

      wire = buildWithUnknowns(false, count, keyLen)
      measureSpread("json/Empty/" & tag, 4000, readEmpty, noAlloc = earlySkip or count == 0)
      measureSpread("json-stream/Empty/" & tag, 2000, streamEmpty)

  wire = buildWithUnknowns(true, 8, 6, escaped = true)
  measureSpread("json/Row/8x6-escaped", 3000, readRow, noAlloc = earlySkip)
  wire = buildWithUnknowns(true, 8, 64, escaped = true)
  measureSpread("json/Row/8x64-escaped", 3000, readRow, noAlloc = earlySkip)
  measureSpread("json-stream/Row/8x64-escaped", 2000, streamRow)

  wire = buildWithUnknowns(false, 8, 64, escaped = true)
  measureSpread("json/Empty/8x64-escaped", 3000, readEmpty, noAlloc = earlySkip)

  # Widths 5, 16, 64 (forward, reversed, random)
  wire = """{"alpha":1,"beta":2,"gamma":3,"delta":4,"epsilon":5}"""
  measureSpread("json/Row5/fwd", 5000, readRow5, noAlloc = true)
  wire = """{"epsilon":5,"delta":4,"gamma":3,"beta":2,"alpha":1}"""
  measureSpread("json/Row5/rev", 5000, readRow5, noAlloc = true)

  row16Val = Row16(f15: 15)
  wire = toJson(row16Val)
  measureSpread("json/Row16/fwd", 3000, readRow16, noAlloc = true)
  var parts16: seq[string] = @[]
  for idx in permute(16):
    parts16.add "\"f" & (if idx < 10: "0" else: "") & $idx & "\":" & $idx
  wire = "{" & parts16.join(",") & "}"
  measureSpread("json/Row16/rand", 3000, readRow16, noAlloc = true)

  row64Val = Row64(f63: 63)
  wire = toJson(row64Val)
  measureSpread("json/Row64/fwd", 1000, readRow64, noAlloc = true)
  var rev64: seq[string] = @[]
  for i in countdown(63, 0):
    rev64.add "\"f" & (if i < 10: "0" else: "") & $i & "\":" & $i
  wire = "{" & rev64.join(",") & "}"
  measureSpread("json/Row64/rev", 1000, readRow64, noAlloc = true)
  var rand64: seq[string] = @[]
  for idx in permute(64):
    rand64.add "\"f" & (if idx < 10: "0" else: "") & $idx & "\":" & $idx
  wire = "{" & rand64.join(",") & "}"
  measureSpread("json/Row64/rand", 1000, readRow64, noAlloc = true)

  # Write benchmarks (isolate writeStaticField)
  rowVal = Row(id: 42, ok: true)
  output = ""
  measureSpread("json-write/Row", 20000, writeRow, noAlloc = true)
  measureSpread("json-write/Row16", 5000, writeRow16, noAlloc = true)
  measureSpread("json-write/Row64", 1500, writeRow64, noAlloc = true)

try: run()
except SerdeFailure as failure: panic diagnostic(failure).message
