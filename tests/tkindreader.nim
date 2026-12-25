## S24 JSON KindReader + peekKind verification (A88, A90):
## - Double peekKind idempotence across whitespace, 1-byte stream chunks, 4096-byte boundary
## - All 6 JSON kinds (null, bool, number, string, array, object) and EOF at current path
## - Identical decode, skipValue, budgets, and errors vs non-peeked reads
## - Malformed tokens after peekKind (1e, 1xyz, 1.5abc, bad escape, truncated string)
## - Manual D: KindReader Recipient codec
import checkcalls
import std/[assertions, opt, streams, strutils]
import sersir, sersir_json, sersir_json/io
from sersir/fields import Skippable

type
  SplitStream = ref object of StreamObj
    bytes: string
    pos: int
    step: int
    cut: int
    reads: int
    eofReads: int
    trapAfter: int

proc splitRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  let src: nil SplitStream = SplitStream(s)
  if src == nil: raise IOError
  inc src.reads
  if src.trapAfter >= 0 and src.pos >= src.trapAfter:
    raise IOError
  if src.pos >= src.bytes.len:
    inc src.eofReads
    if src.eofReads > 16: raise IOError
    return 0
  var limit = min(part.b - part.a + 1, src.bytes.len - src.pos)
  if src.step > 0: limit = min(limit, src.step)
  if src.cut > 0 and src.pos < src.cut:
    limit = min(limit, src.cut - src.pos)
  if src.trapAfter >= 0 and src.pos < src.trapAfter:
    limit = min(limit, src.trapAfter - src.pos)
  for i in 0 ..< limit:
    buffer[part.a + i] = src.bytes[src.pos + i]
  src.pos += limit
  result = limit

proc makeStream(text: string; step = 0; cut = 0; trapAfter = -1): SplitStream =
  SplitStream(bytes: text, step: step, cut: cut, trapAfter: trapAfter, readDataStrImpl: splitRead)

proc expectErr(e: SerdeError; kind: ErrorKind; path: string) =
  assert e.kind == kind, "expected " & $kind & " at '" & path & "', got " & $e.kind & " at '" & e.path & "': " &
    e.message
  assert e.path == path, "expected path '" & path & "', got '" & e.path & "' (" & $e.kind & ": " & e.message & ")"
  assert e.message.len > 0

# Generic wrappers: Peeked[T] calls peekKind twice before decoding T;
# PeekedSkip calls peekKind twice then skipValue; PlainSkip calls skipValue directly.
type
  Peeked[T] = object
    kind: ValueKind
    val: T
  PeekedSkip = object
    kind: ValueKind
  PlainSkip = object
  PeekOnly = object
    kind: ValueKind

proc deserialize*[D: KindReader; T: Deserializable[D]](d: var D; t: typedesc[Peeked[T]]):
    Peeked[T] {.raises: SerdeFailure.} =
  let first = d.peekKind()
  let second = d.peekKind()
  assert first == second
  result = Peeked[T](kind: first, val: deserialize(d, T))

proc deserialize*[D: KindReader and Skippable](d: var D; t: typedesc[PeekedSkip]):
    PeekedSkip {.raises: SerdeFailure.} =
  let first = d.peekKind()
  let second = d.peekKind()
  assert first == second
  d.skipValue()
  result = PeekedSkip(kind: first)

proc deserialize*[D: Deserializer and Skippable](d: var D; t: typedesc[PlainSkip]):
    PlainSkip {.raises: SerdeFailure.} =
  d.skipValue()
  result = PlainSkip()

proc deserialize*[D: KindReader](d: var D; t: typedesc[PeekOnly]): PeekOnly {.raises: SerdeFailure.} =
  let first = d.peekKind()
  let second = d.peekKind()
  assert first == second
  result = PeekOnly(kind: first)

type
  Pair {.serde.} = object
    a: int

  WrapPeek[T] {.serde.} = object
    chat_id: Peeked[T]

  WrapPlain[T] {.serde.} = object
    chat_id: T

  WrapPeekSkip {.serde.} = object
    chat_id: PeekedSkip

  WrapPlainSkip {.serde.} = object
    chat_id: PlainSkip

  Recipient = object
    case
    of ChatNumber: number: int64
    of Channel: username: string

  Target {.serde.} = object
    chat_id: Recipient

proc deserialize*[D: KindReader](d: var D; t: typedesc[Recipient]): Recipient {.raises: SerdeFailure.} =
  let first = d.peekKind()
  let second = d.peekKind()
  assert first == second
  case first
  of vkNumber:
    result = Recipient.ChatNumber(number: deserialize(d, int64))
  of vkString:
    result = Recipient.Channel(username: deserialize(d, string))
  else:
    reject(wrongType, "expected chat ID or username")

# ---- A88: Double peekKind across all 6 kinds, whitespace, 1-byte chunks, 4096-byte boundary ----
template verifyAllModes(wire, T, expectedKind, expectedVal: untyped;
    budget: DecodeLimits = DefaultDecodeLimits) {.untyped.} =
  block:
    let w = wire
    let lim = budget
    # Buffer modes
    let p1 = must(fromJson(w, Peeked[T], lim))
    assert p1.kind == expectedKind and p1.val == expectedVal
    assert must(fromJson(w, T, lim)) == expectedVal
    assert must(fromJson(w, PeekedSkip, lim)).kind == expectedKind
    discard must(fromJson(w, PlainSkip, lim))

    let pv = must(fromJsonView(w, Peeked[T], true, lim))
    assert pv.kind == expectedKind and pv.val == expectedVal
    let pb = must(fromJsonBorrowed(w, Peeked[T], lim))
    assert pb.value.kind == expectedKind and pb.value.val == expectedVal

    # Stream modes: full, 1-byte chunk, 2-byte chunk, every cut, and 4096-byte boundary
    let ps = must(readJson(newStringStream(w), Peeked[T], lim))
    assert ps.kind == expectedKind and ps.val == expectedVal
    assert must(readJson(newStringStream(w), T, lim)) == expectedVal
    assert must(readJson(newStringStream(w), PeekedSkip, lim)).kind == expectedKind

    for step in [1, 2]:
      let pStep = must(readJson(makeStream(w, step = step), Peeked[T], lim))
      assert pStep.kind == expectedKind and pStep.val == expectedVal
      assert must(readJson(makeStream(w, step = step), T, lim)) == expectedVal
      assert must(readJson(makeStream(w, step = step), PeekedSkip, lim)).kind == expectedKind
      discard must(readJson(makeStream(w, step = step), PlainSkip, lim))

    for cut in 1 ..< w.len:
      let pCut = must(readJson(makeStream(w, cut = cut), Peeked[T], lim))
      assert pCut.kind == expectedKind and pCut.val == expectedVal

    if lim.maxInputBytes == high(int):
      let padded = repeat(" ", 4095) & w
      let pCross = must(readJson(newStringStream(padded), Peeked[T], lim))
      assert pCross.kind == expectedKind and pCross.val == expectedVal
      assert must(readJson(newStringStream(padded), PeekedSkip, lim)).kind == expectedKind

block coreKindsAndWhitespace:
  proc `==`(a, b: Opt[int]): bool =
    a.isSome == b.isSome and (not a.isSome or a.get(0) == b.get(0))
  verifyAllModes(" \t\r\n null \n", Opt[int], vkNull, none[int]())
  verifyAllModes("  true ", bool, vkBool, true)
  verifyAllModes("\n\tfalse", bool, vkBool, false)
  verifyAllModes("   0", int64, vkNumber, 0'i64)
  verifyAllModes(" \r\n -42 ", int64, vkNumber, -42'i64)
  verifyAllModes(" 3.5 ", float64, vkNumber, 3.5'f64)
  verifyAllModes("  \"hello\\nworld\" ", string, vkString, "hello\nworld")
  verifyAllModes(" [ 1 , 2 ] ", seq[int], vkArray, @[1, 2])
  verifyAllModes(" { \"a\" : 7 } ", Pair, vkObject, Pair(a: 7))

# Exact tight budgets: peekKind must not charge maxInputBytes, maxTotalItems, maxDepth, or maxStringBytes twice.
block budgetEquivalence:
  let tightInput = "  42"
  let exactBudget = DecodeLimits(maxInputBytes: tightInput.len)
  verifyAllModes(tightInput, int64, vkNumber, 42'i64, exactBudget)

  let overBudget = DecodeLimits(maxInputBytes: tightInput.len - 1)
  expectErr(rejected(fromJson(tightInput, Peeked[int64], overBudget)), outOfRange, "")
  expectErr(rejected(fromJson(tightInput, int64, overBudget)), outOfRange, "")
  expectErr(rejected(readJson(makeStream(tightInput, step = 1), Peeked[int64], overBudget)), outOfRange, "")
  expectErr(rejected(readJson(makeStream(tightInput, step = 1), int64, overBudget)), outOfRange, "")

  let arrWire = " [ 1 , 2 ] "
  let exactItems = DecodeLimits(maxDepth: 1, maxItems: 2, maxTotalItems: 2, maxInputBytes: arrWire.len)
  verifyAllModes(arrWire, seq[int], vkArray, @[1, 2], exactItems)

  let strWire = " \"abcd\" "
  let exactStr = DecodeLimits(maxStringBytes: 4, maxInputBytes: strWire.len)
  verifyAllModes(strWire, string, vkString, "abcd", exactStr)

# Sequential values inside an array: double peekKind must never swallow the first byte of the next value.
type
  MixedSeq = object
    kinds: seq[ValueKind]

proc deserialize*[D: KindReader and Skippable](d: var D; t: typedesc[MixedSeq]):
    MixedSeq {.raises: SerdeFailure.} =
  let first = d.peekKind()
  assert first == vkArray and d.peekKind() == vkArray
  let count = d.openSeq()
  var i = 0
  var ks: seq[ValueKind] = @[]
  while d.nextElement(ElementPosition(i), count):
    atPath($i):
      let k1 = d.peekKind()
      let k2 = d.peekKind()
      assert k1 == k2
      ks.add k1
      d.skipValue()
    inc i
  d.closeSeq()
  result = MixedSeq(kinds: move(ks))

block sequenceBoundaries:
  let wire = """[ null , true , false , -7 , 1.25 , "hi" , [ 1 ] , { "k" : 2 } ]"""
  let expected = @[vkNull, vkBool, vkBool, vkNumber, vkNumber, vkString, vkArray, vkObject]
  assert must(fromJson(wire, MixedSeq)).kinds == expected
  assert must(readJson(newStringStream(wire), MixedSeq)).kinds == expected
  assert must(readJson(makeStream(wire, step = 1), MixedSeq)).kinds == expected
  assert must(readJson(makeStream(wire, step = 2), MixedSeq)).kinds == expected
  for cut in 1 ..< wire.len:
    assert must(readJson(makeStream(wire, cut = cut), MixedSeq)).kinds == expected

# Trap right after first value byte in 1-byte chunk mode: double peekKind stops at first non-ws byte.
type
  PeekTrapCheck = object

proc deserialize*[D: KindReader](d: var D; t: typedesc[PeekTrapCheck]): PeekTrapCheck {.raises: SerdeFailure.} =
  let k1 = d.peekKind()
  let k2 = d.peekKind()
  assert k1 == vkNumber and k2 == vkNumber
  reject(invalidValue, "stopped after double peek")

block doesNotReadPastFirstByte:
  # "   123": whitespace at 0,1,2; first value byte '1' at index 3; trap at index 4 ('2').
  # If double peekKind read past '1', splitRead would raise IOError -> ioFailure instead of invalidValue.
  let s = makeStream("   123", step = 1, trapAfter = 4)
  let e = rejected(readJson(s, PeekTrapCheck))
  expectErr(e, invalidValue, "")
  assert s.pos == 4 and s.reads == 4

# EOF and invalid leading byte at root and nested path
block eofAndBadLead:
  for wire in ["", "   \t\r\n"]:
    expectErr(rejected(fromJson(wire, PeekOnly)), invalidSyntax, "")
    expectErr(rejected(fromJson(wire, int)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(wire, step = 1), PeekOnly)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(wire, step = 1), int)), invalidSyntax, "")

  for wire in ["""{"chat_id":""", """{"chat_id":   """, """{"chat_id":}""", """{"chat_id":,}""", """{"chat_id":x}"""]:
    expectErr(rejected(fromJson(wire, WrapPeek[int])), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(wire, WrapPlain[int])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(wire, step = 1), WrapPeek[int])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(wire, step = 1), WrapPlain[int])), invalidSyntax, "/chat_id")

  # Raw NUL in JSON
  expectErr(rejected(fromJson("\0", PeekOnly)), invalidSyntax, "")
  expectErr(rejected(readJson(makeStream("\0", step = 1), PeekOnly)), invalidSyntax, "")

# ---- Manual D: KindReader Recipient checks ----
block recipientChecks:
  let rNumBuf = must(fromJson("""{"chat_id": -1009876543210}""", Target))
  case rNumBuf.chat_id
  of ChatNumber(n): assert n == -1009876543210'i64
  else: assert false

  let rNumStream = must(readJson(makeStream("""{"chat_id": -1009876543210}""", step = 1), Target))
  case rNumStream.chat_id
  of ChatNumber(n): assert n == -1009876543210'i64
  else: assert false

  let rStrBuf = must(fromJson("""{"chat_id": "@news"}""", Target))
  case rStrBuf.chat_id
  of Channel(name): assert name == "@news"
  else: assert false

  let rStrStream = must(readJson(makeStream("""{"chat_id": "@news"}""", step = 1), Target))
  case rStrStream.chat_id
  of Channel(name): assert name == "@news"
  else: assert false

  # true, object, array, null, and float (1.5 peeks as vkNumber, then int64 fails wrongType without trying Channel)
  for bad in ["""{"chat_id": true}""", """{"chat_id": {"id": 1}}""", """{"chat_id": [1]}""",
      """{"chat_id": null}""", """{"chat_id": 1.5}"""]:
    expectErr(rejected(fromJson(bad, Target)), wrongType, "/chat_id")
    expectErr(rejected(readJson(makeStream(bad, step = 1), Target)), wrongType, "/chat_id")

# ---- A90: Malformed tokens after peekKind vs plain decode and skip ----
template checkMalformed(T, wire, expectedPath: untyped) {.untyped.} =
  block:
    let w = wire
    let path = expectedPath
    # Buffer: peeked decode, plain decode, peeked skip, plain skip
    expectErr(rejected(fromJson(w, Peeked[T])), invalidSyntax, path)
    expectErr(rejected(fromJson(w, T)), invalidSyntax, path)
    expectErr(rejected(fromJson(w, PeekedSkip)), invalidSyntax, path)
    expectErr(rejected(fromJson(w, PlainSkip)), invalidSyntax, path)

    # Stream (full, 1-byte chunk, cuts, 4096-byte boundary): no hang, identical kind/path
    expectErr(rejected(readJson(newStringStream(w), Peeked[T])), invalidSyntax, path)
    expectErr(rejected(readJson(newStringStream(w), T)), invalidSyntax, path)
    expectErr(rejected(readJson(newStringStream(w), PeekedSkip)), invalidSyntax, path)
    expectErr(rejected(readJson(newStringStream(w), PlainSkip)), invalidSyntax, path)

    let s1 = makeStream(w, step = 1)
    expectErr(rejected(readJson(s1, Peeked[T])), invalidSyntax, path)
    assert s1.eofReads <= 2
    let s2 = makeStream(w, step = 1)
    expectErr(rejected(readJson(s2, T)), invalidSyntax, path)
    assert s2.eofReads <= 2
    let s3 = makeStream(w, step = 1)
    expectErr(rejected(readJson(s3, PeekedSkip)), invalidSyntax, path)
    assert s3.eofReads <= 2
    let s4 = makeStream(w, step = 1)
    expectErr(rejected(readJson(s4, PlainSkip)), invalidSyntax, path)
    assert s4.eofReads <= 2

    for cut in 1 ..< w.len:
      expectErr(rejected(readJson(makeStream(w, cut = cut), Peeked[T])), invalidSyntax, path)
      expectErr(rejected(readJson(makeStream(w, cut = cut), PeekedSkip)), invalidSyntax, path)

    let padded = repeat(" ", 4095) & w
    expectErr(rejected(readJson(newStringStream(padded), Peeked[T])), invalidSyntax, path)
    expectErr(rejected(readJson(newStringStream(padded), PeekedSkip)), invalidSyntax, path)

block a90MalformedTokens:
  # Numbers: 1e, 1xyz, 1.5abc at root
  for badNum in ["1e", " 1e ", "1xyz", "1.5abc"]:
    checkMalformed(int64, badNum, "")
    checkMalformed(float64, badNum, "")
    expectErr(rejected(fromJson(badNum, Recipient)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(badNum, step = 1), Recipient)), invalidSyntax, "")

    let objWire = """{"chat_id":""" & badNum & "}"
    expectErr(rejected(fromJson(objWire, WrapPeek[int64])), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPlain[int64])), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPeekSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPlainSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, Target)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPeek[int64])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPlain[int64])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPeekSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPlainSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), Target)), invalidSyntax, "/chat_id")

  # Bad escape and truncated string at root and nested path
  for badStr in ["\"bad\\q\"", "\"\\u123\"", "\"unterminated", " \"unterminated"]:
    checkMalformed(string, badStr, "")
    expectErr(rejected(fromJson(badStr, Recipient)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(badStr, step = 1), Recipient)), invalidSyntax, "")

    let objWire = """{"chat_id":""" & badStr
    expectErr(rejected(fromJson(objWire, WrapPeek[string])), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPlain[string])), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPeekSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, WrapPlainSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(fromJson(objWire, Target)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPeek[string])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPlain[string])), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPeekSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), WrapPlainSkip)), invalidSyntax, "/chat_id")
    expectErr(rejected(readJson(makeStream(objWire, step = 1), Target)), invalidSyntax, "/chat_id")

  # Inside array at /1
  for badItem in ["1e", "1xyz", "1.5abc", "\"bad\\q\"", "\"trunc"]:
    let arrWire = "[0," & badItem & "]"
    expectErr(rejected(fromJson(arrWire, seq[PeekedSkip])), invalidSyntax, "/1")
    expectErr(rejected(fromJson(arrWire, seq[PlainSkip])), invalidSyntax, "/1")
    expectErr(rejected(readJson(makeStream(arrWire, step = 1), seq[PeekedSkip])), invalidSyntax, "/1")
    expectErr(rejected(readJson(makeStream(arrWire, step = 1), seq[PlainSkip])), invalidSyntax, "/1")

  # Tight input budget on malformed tokens: peekKind must not double-charge maxInputBytes.
  for badTok in ["1xyz", "1.5abc", "\"bad\\q\""]:
    let exact = DecodeLimits(maxInputBytes: badTok.len)
    expectErr(rejected(fromJson(badTok, PeekedSkip, exact)), invalidSyntax, "")
    expectErr(rejected(fromJson(badTok, PlainSkip, exact)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(badTok, step = 1), PeekedSkip, exact)), invalidSyntax, "")
    expectErr(rejected(readJson(makeStream(badTok, step = 1), PlainSkip, exact)), invalidSyntax, "")
