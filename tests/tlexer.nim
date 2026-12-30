## Buffer and streaming JSON lexer equivalence: token boundaries, container
## delimiters, document completion, skipping, limits, and arbitrary stream splits.
import checkcalls
import std/[assertions, opt, streams, strutils]
import sersir, sersir_json, sersir_json/io

type
  SplitStream = ref object of StreamObj
    bytes: string
    pos: int
    step: int      # > 0: max bytes per read
    cut: int       # > 0: split once at byte offset `cut`
    reads: int
    eofReads: int
    trapAfter: int # >= 0: raising IOError if reading at or past this offset

proc splitRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  let src: nil SplitStream = SplitStream(s)
  if src == nil: raise IOError
  inc src.reads
  if src.trapAfter >= 0 and src.pos >= src.trapAfter:
    raise IOError
  if src.pos >= src.bytes.len:
    inc src.eofReads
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

proc checkFailAllSplits[T](text: string; t: typedesc[T]; expectedKind: ErrorKind; expectedPath: string;
    lim: DecodeLimits = DefaultDecodeLimits) {.untyped.} =
  expectErr(rejected(fromJson(text, T, lim)), expectedKind, expectedPath)
  expectErr(rejected(fromJsonView(text, T, true, lim)), expectedKind, expectedPath)
  expectErr(rejected(fromJsonBorrowed(text, T, lim)), expectedKind, expectedPath)
  expectErr(rejected(readJson(newStringStream(text), T, lim)), expectedKind, expectedPath)
  for step in [1, 2, 3]:
    expectErr(rejected(readJson(makeStream(text, step = step), T, lim)), expectedKind, expectedPath)
  for cut in 1 ..< text.len:
    expectErr(rejected(readJson(makeStream(text, cut = cut), T, lim)), expectedKind, expectedPath)
  if lim.maxInputBytes == high(int):
    # Cross the 4096-byte internal stream buffer boundary at every offset inside the wire text.
    for offset in 1 ..< text.len:
      let padded = repeat(" ", 4096 - offset) & text
      expectErr(rejected(readJson(newStringStream(padded), T, lim)), expectedKind, expectedPath)

template checkOkAllSplits(wire, T, verify: untyped; budget: DecodeLimits = DefaultDecodeLimits) {.untyped.} =
  block:
    let text = wire
    let lim = budget
    block:
      let it {.inject.} = must(fromJson(text, T, lim))
      verify
    block:
      let it {.inject.} = must(fromJsonView(text, T, true, lim))
      verify
    block:
      let doc = must(fromJsonBorrowed(text, T, lim))
      let it {.inject.} = doc.value
      verify
    block:
      let it {.inject.} = must(readJson(newStringStream(text), T, lim))
      verify
    for step in [1, 2, 3]:
      let it {.inject.} = must(readJson(makeStream(text, step = step), T, lim))
      verify
    for cut in 1 ..< text.len:
      let it {.inject.} = must(readJson(makeStream(text, cut = cut), T, lim))
      verify
    if lim.maxInputBytes == high(int):
      for offset in 1 ..< text.len:
        let padded = repeat(" ", 4096 - offset) & text
        let it {.inject.} = must(readJson(newStringStream(padded), T, lim))
        verify

var observedUnknown {.threadvar.}: seq[string]
proc recordUnknown(key: string) =
  observedUnknown.add key

type
  Rec {.serde.} = object
    id {.aliases("old_id").}: int

  WithSkipped {.serde.} = object
    id: int
    ignored {.skipped, aliases("old_ign").}: int

  WithSkipDeser {.deserialize.} = object
    id: int
    ignored {.skipDeserializing, aliases("old_ign").}: int

  WithOpt {.serde.} = object
    id: Opt[int]

  WithScalar {.serde.} = object
    name: string
    flag: bool
    weight: float64

  Holder {.serde.} = object
    xs: seq[int]

  Outer {.serde.} = object
    nested: Rec

  StrictRec {.serde(denyUnknownFields).} = object
    id: int

  ObservedRec {.serde(onUnknownKeys(recordUnknown)).} = object
    id: int

  # Exercises skipValue immediately after readPresence (peek without consuming).
  Skippable = concept of Deserializer
    proc skipValue(d: var Self) {.raises: SerdeFailure.}

  PeekSkip = object
    hadValue: bool

  PeekBox {.serde.} = object
    v: PeekSkip

  ProbedInt = distinct int
  ProbedRec {.serde.} = object
    id: ProbedInt

var readCountDuringField {.threadvar.}: int
var probedFieldCalls {.threadvar.}: int
var activeStream {.threadvar.}: nil SplitStream

proc deserialize*[D: Skippable](d: var D; t: typedesc[PeekSkip]): PeekSkip {.raises: SerdeFailure.} =
  if d.readPresence():
    d.skipValue()
    result = PeekSkip(hadValue: true)
  else:
    result = PeekSkip(hadValue: false)

proc deserialize*[D: Deserializer](d: var D; t: typedesc[ProbedInt]): ProbedInt {.raises: SerdeFailure.} =
  let n = deserialize(d, int)
  inc probedFieldCalls
  if activeStream != nil: readCountDuringField = activeStream.pos
  result = ProbedInt(n)

# --- A37: {"id":1xyz} -> invalidSyntax /id across buffer and every stream split ---
for wire in ["""{"id":1xyz}""", """{ "id" : 1xyz }""", """{"\u0069d":1xyz}""", """{"old_id":1xyz}"""]:
  let expectedPath = if wire.contains("old_id"): "/old_id" else: "/id"
  checkFailAllSplits(wire, Rec, invalidSyntax, expectedPath)

# Bare keywords and other scalar types with glued garbage also fail at token path.
checkFailAllSplits("""{"name":"a","flag":truexyz,"weight":1.0}""", WithScalar, invalidSyntax, "/flag")
checkFailAllSplits("""{"name":"a","flag":falsexyz,"weight":1.0}""", WithScalar, invalidSyntax, "/flag")
checkFailAllSplits("""{"name":"a","flag":true,"weight":1.5abc}""", WithScalar, invalidSyntax, "/weight")
checkFailAllSplits("""{"name":"a","flag":true,"weight":1e99999xyz}""", WithScalar, invalidSyntax, "/weight")
checkFailAllSplits("""{"name":1xyz,"flag":true,"weight":1.0}""", WithScalar, invalidSyntax, "/name")
checkFailAllSplits("""{"name":"a","flag":1xyz,"weight":1.0}""", WithScalar, invalidSyntax, "/flag")
checkFailAllSplits("""{"id":nullxyz}""", WithOpt, invalidSyntax, "/id")
checkFailAllSplits("""{"id":1xyz}""", WithOpt, invalidSyntax, "/id")
checkFailAllSplits("""{"id":truexyz}""", Rec, invalidSyntax, "/id")
checkFailAllSplits("""{"id":nullxyz}""", Rec, invalidSyntax, "/id")

# --- A38: {"id":1} {} -> trailingData at root "", single finishRead call ---
for wire in ["""{"id":1} {}""", """{"id":1}{}""", """{"id":1} 2""", """{"id":1} true""", """{"id":1} "x" """]:
  checkFailAllSplits(wire, Rec, trailingData, "")

# Verify single finishRead call: deserialize completes at '}' without reading trailing bytes,
# and finishRead runs exactly once afterward (stopping at the first trailing token).
block:
  # Trailing object with trap right after the opening '{' of the trailing object.
  let trailingWire = """{"id":1} {!"""
  let stream = makeStream(trailingWire, step = 1, trapAfter = 10)
  activeStream = stream
  readCountDuringField = -1
  expectErr(rejected(readJson(stream, ProbedRec)), trailingData, "")
  # During readInt on 1-byte stream, the scanner stopped at '}' (byte index 7, so pos == 8).
  assert readCountDuringField == 8
  # finishRead ran once: skipped ' ' (index 8) and stopped at '{' (index 9, pos == 10), never hitting trap at 10.
  assert stream.pos == 10 and stream.eofReads == 0

  # Valid document calls finishRead once and observes EOF exactly once.
  let cleanWire = """{"id":1}"""
  let cleanStream = makeStream(cleanWire, step = 1)
  activeStream = cleanStream
  readCountDuringField = -1
  let ok = must(readJson(cleanStream, ProbedRec))
  assert int(ok.id) == 1 and readCountDuringField == 8
  assert cleanStream.pos == cleanWire.len and cleanStream.eofReads == 1
  # Verify ViewReader as well: deserialize completes on {"id":1} {} before finishRead fails,
  # while {"id":1xyz} {} fails inside the field codec before returning.
  activeStream = nil
  probedFieldCalls = 0
  expectErr(rejected(fromJson("""{"id":1} {}""", ProbedRec)), trailingData, "")
  assert probedFieldCalls == 1
  probedFieldCalls = 0
  expectErr(rejected(fromJson("""{"id":1xyz} {}""", ProbedRec)), invalidSyntax, "/id")
  assert probedFieldCalls == 0

# --- A68: root and /id int cases (1xyz, 1 2, 1.5, 1.5abc, 1e) + skip does not require int ---
for bad in ["1xyz", "1.5abc", "1e", "1e+", "1e-", "1.", "1.e2", "1e2abc", "1.2.3", "0x1", "1_0", "1\0"]:
  checkFailAllSplits(bad, int, invalidSyntax, "")
  checkFailAllSplits(bad, int64, invalidSyntax, "")
  checkFailAllSplits(bad, uint64, invalidSyntax, "")
  checkFailAllSplits(bad, float64, invalidSyntax, "")
  checkFailAllSplits("{\"id\":" & bad & "}", Rec, invalidSyntax, "/id")

# Token boundary checked BEFORE range/signedness overflow.
checkFailAllSplits("18446744073709551616xyz", uint64, invalidSyntax, "")
checkFailAllSplits("-1xyz", uint64, invalidSyntax, "")
checkFailAllSplits("9223372036854775808xyz", int64, invalidSyntax, "")
checkFailAllSplits("1e99999xyz", float64, invalidSyntax, "")

# Valid non-integer numbers -> wrongType for int, valid for float and skipValue.
for nonInt in ["1.5", "1e2", "-0.5", "18446744073709551616.0"]:
  checkFailAllSplits(nonInt, int, wrongType, "")
  checkFailAllSplits(nonInt, uint64, wrongType, "")
  checkFailAllSplits("{\"id\":" & nonInt & "}", Rec, wrongType, "/id")
  checkOkAllSplits("{\"id\":1,\"extra\":" & nonInt & "}", Rec):
    assert it.id == 1
  checkOkAllSplits("{\"id\":1,\"ignored\":" & nonInt & "}", WithSkipped):
    assert it.id == 1

checkOkAllSplits("1.5", float64):
  assert it == 1.5
checkOkAllSplits("""{"id":1,"extra":1e99999}""", Rec):
  assert it.id == 1
checkOkAllSplits("""{"id":1,"ignored":1e99999}""", WithSkipped):
  assert it.id == 1

# 1 2: trailingData after root value, invalidSyntax at container path inside a record/array.
checkFailAllSplits("1 2", int, trailingData, "")
checkFailAllSplits("1.5 2", float64, trailingData, "")
checkFailAllSplits("true false", bool, trailingData, "")
checkFailAllSplits("null 2", Opt[int], trailingData, "")
checkFailAllSplits("""{"id":1 2}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"nested":{"id":1 2}}""", Outer, invalidSyntax, "/nested")
checkFailAllSplits("""{"id":null 2}""", WithOpt, invalidSyntax, "")
checkFailAllSplits("""{"name":"a","flag":true 2,"weight":1.0}""", WithScalar, invalidSyntax, "")

# --- A102: collections, unknown nested objects, known skipped fields, skip after peek,
# trailing NUL/data, limits, and never calling finishRead after failure ---

# Collections: token error at element path, separator error at container path.
checkFailAllSplits("[1xyz]", seq[int], invalidSyntax, "/0")
checkFailAllSplits("[1,1xyz]", seq[int], invalidSyntax, "/1")
checkFailAllSplits("""[{"id":1},{"id":1xyz}]""", seq[Rec], invalidSyntax, "/1/id")
checkFailAllSplits("""{"xs":[1,1xyz]}""", Holder, invalidSyntax, "/xs/1")
checkFailAllSplits("[1 2]", seq[int], invalidSyntax, "")
checkFailAllSplits("""[{"id":1 2}]""", seq[Rec], invalidSyntax, "/0")
checkFailAllSplits("""{"xs":[1 2]}""", Holder, invalidSyntax, "/xs")
checkFailAllSplits("[1\0]", seq[int], invalidSyntax, "/0")

# readJsonArray parity across splits, trailing data, and trailing NUL.
proc noop(n: var int; item: sink int) {.raises: SerdeFailure.} = n += item
for wire in ["[1xyz]", "[1,1xyz]", "[1 2]", "[1] {}", "[1]\0", "[1\0]"]:
  let expectedKind = if wire == "[1] {}": trailingData else: invalidSyntax
  let expectedPath =
    if wire in ["[1xyz]", "[1\0]"]: "/0"
    elif wire == "[1,1xyz]": "/1"
    else: ""
  var acc = 0
  expectErr(rejected(readJsonArray(newStringStream(wire), int, acc, noop)), expectedKind, expectedPath)
  for step in [1, 2, 3]:
    acc = 0
    expectErr(rejected(readJsonArray(makeStream(wire, step = step), int, acc, noop)), expectedKind, expectedPath)
  for cut in 1 ..< wire.len:
    acc = 0
    expectErr(rejected(readJsonArray(makeStream(wire, cut = cut), int, acc, noop)), expectedKind, expectedPath)

# Unknown nested objects and scalars (both orders, escaped keys, silent skip, callback, strict).
for wire in [
    """{"id":1,"extra":1xyz}""",
    """{"extra":1xyz,"id":1}""",
    """{"id":1,"extra":{"nested":1xyz}}""",
    """{"extra":{"nested":[1,1xyz]},"id":1}""",
    """{"id":1,"extra":{"nested":1 2}}""",
    """{"id":1,"extra":[1 2]}""",
    "{\"id\":1,\"extra\":1\0}"]:
  checkFailAllSplits(wire, Rec, invalidSyntax, "/extra")

checkFailAllSplits("""{"\u0065xtra/~":{"a":1xyz},"id":1}""", Rec, invalidSyntax, "/extra~1~0")
checkFailAllSplits("""{"":1xyz,"id":1}""", Rec, invalidSyntax, "/")
checkFailAllSplits("""{"":1 2,"id":1}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"id":1,"extra":1 2}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"extra":{"a":1} 2,"id":1}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"id":1{}}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"id":1"a"}""", Rec, invalidSyntax, "")
checkFailAllSplits("1{}", int, trailingData, "")
checkFailAllSplits("1\"a\"", int, trailingData, "")

# Unknown key with onUnknownKeys callback (non-early-skip path) and denyUnknownFields.
observedUnknown.setLen(0)
expectErr(rejected(fromJson("""{"id":1,"extra":{"a":1xyz}}""", ObservedRec)), invalidSyntax, "/extra")
assert observedUnknown == @["extra"]
observedUnknown.setLen(0)
expectErr(rejected(readJson(makeStream("""{"id":1,"extra":{"a":1xyz}}""", step = 1), ObservedRec)),
  invalidSyntax, "/extra")
assert observedUnknown == @["extra"]
checkFailAllSplits("""{"id":1,"extra":1xyz}""", StrictRec, unknownField, "/extra")

# Known skipped field (both `skipped` and `skipDeserializing`, both orders, escaped key, alias, nested object, separator error).
for wire in [
    """{"id":1,"ignored":1xyz}""",
    """{"ignored":1xyz,"id":1}""",
    """{"id":1,"\u0069gnored":1xyz}""",
    """{"id":1,"ignored":{"nested":1xyz}}""",
    """{"id":1,"ignored":{"a":1 2}}""",
    """{"id":1,"ignored":[1 2]}""",
    "{\"id\":1,\"ignored\":1\0}"]:
  checkFailAllSplits(wire, WithSkipped, invalidSyntax, "/ignored")
  checkFailAllSplits(wire, WithSkipDeser, invalidSyntax, "/ignored")

checkFailAllSplits("""{"id":1,"old_ign":1xyz}""", WithSkipped, invalidSyntax, "/old_ign")
checkFailAllSplits("""{"id":1,"old_ign":1xyz}""", WithSkipDeser, invalidSyntax, "/old_ign")
checkFailAllSplits("""{"id":1,"ignored":1 2}""", WithSkipped, invalidSyntax, "")
checkFailAllSplits("""{"ignored":{"a":1} 2,"id":1}""", WithSkipped, invalidSyntax, "")
checkFailAllSplits("""{"id":1,"ignored":1 2}""", WithSkipDeser, invalidSyntax, "")

# Skip after peek (readPresence followed by skipValue).
checkOkAllSplits("""{"v":null}""", PeekBox):
  assert not it.v.hadValue
checkOkAllSplits("""{"v":1.5}""", PeekBox):
  assert it.v.hadValue
checkOkAllSplits("""{"v":{"a":[1e99999,true,"λ\u0061"]}}""", PeekBox):
  assert it.v.hadValue
checkFailAllSplits("""{"v":1xyz}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":{"a":1xyz}}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":[1xyz]}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":[1 2]}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":{"a":1 2}}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("{\"v\":1\0}", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":truexyz}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":nullxyz}""", PeekBox, invalidSyntax, "/v")
checkFailAllSplits("""{"v":1 2}""", PeekBox, invalidSyntax, "")
checkFailAllSplits("""{"v":null 2}""", PeekBox, invalidSyntax, "")
checkFailAllSplits("1xyz", PeekSkip, invalidSyntax, "")
checkFailAllSplits("nullxyz", PeekSkip, invalidSyntax, "")
checkFailAllSplits("1 2", PeekSkip, trailingData, "")
checkFailAllSplits("null 2", PeekSkip, trailingData, "")

# Trailing NUL and embedded NUL after complete values across all splits.
for wire in ["1 \0", "true\0", "null\0", "\"ok\"\0", "{\"id\":1}\0", "{\"id\":1} \0", "{\"id\":1}\0{}"]:
  if wire.startsWith("{"):
    checkFailAllSplits(wire, Rec, invalidSyntax, "")
  elif wire.startsWith("\""):
    checkFailAllSplits(wire, string, invalidSyntax, "")
  elif wire.startsWith("true"):
    checkFailAllSplits(wire, bool, invalidSyntax, "")
  elif wire.startsWith("null"):
    checkFailAllSplits(wire, Opt[int], invalidSyntax, "")
  else:
    checkFailAllSplits(wire, int, invalidSyntax, "")

# Invalid empty/truncated/non-value starts and malformed bare tokens agree across buffer and stream.
for bad in ["", "   ", "xyz", "+1", "}", "]", ",", "1xyz", "truexyz", "nullxyz"]:
  checkFailAllSplits(bad, int, invalidSyntax, "")
  checkFailAllSplits(bad, string, invalidSyntax, "")
  checkFailAllSplits(bad, bool, invalidSyntax, "")
  checkFailAllSplits(bad, seq[int], invalidSyntax, "")
  checkFailAllSplits(bad, Rec, invalidSyntax, "")
checkFailAllSplits("[", seq[int], invalidSyntax, "", DecodeLimits(maxItems: 0))
checkFailAllSplits("{", Rec, invalidSyntax, "", DecodeLimits(maxItems: 0))
checkFailAllSplits("{1:2}", Rec, invalidSyntax, "")
checkFailAllSplits("""{"id":1, true:2}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"extra":{null:2}}""", Rec, invalidSyntax, "/extra")
checkFailAllSplits("""{"id":1,}""", Rec, invalidSyntax, "")
checkFailAllSplits("""{"id":}""", Rec, invalidSyntax, "/id")
checkFailAllSplits("""{"id":1,"extra":{"a":1,}}""", Rec, invalidSyntax, "/extra")

# Invalid string when expecting int must agree on wrongType (never outOfRange or invalidSyntax).
checkFailAllSplits("""{"id":"unterminated""", Rec, wrongType, "/id")
checkFailAllSplits("""{"id":"abcdef"}""", Rec, wrongType, "/id", DecodeLimits(maxStringBytes: 2))

# Budgets/limits preserved identically across buffer and stream splits, including skipped values.
let limit = DecodeLimits(maxStringBytes: 5)
for prefix in ["\"abcdef", "\"ab\\ncde", "\"\\u0061bcdef"]:
  for tail in ["", "\"", "\raz\"", "\0"]:
    let token = prefix & tail
    checkFailAllSplits(token, string, outOfRange, "", limit)
    checkFailAllSplits("{" & token, Rec, outOfRange, "", limit)
    checkFailAllSplits("{\"extra\":" & token, Rec, outOfRange, "/extra", limit)
for token in ["\"abcde", "\"abcde\r", "\"a\\nbcd\r", "\"\\u0061bcd\\"]:
  checkFailAllSplits(token, string, invalidSyntax, "", limit)
for suffix in ["\\", "\\u", "\\u00", "\\ud83c\\udf0", "\\q" & repeat("a", 16)]:
  checkFailAllSplits("\"\\u0061" & suffix, string, invalidSyntax, "", DecodeLimits(maxStringBytes: 1))
checkFailAllSplits("\"\\u0061\\ud83c\\udf0d\"", string, outOfRange, "", DecodeLimits(maxStringBytes: 1))

checkFailAllSplits("""{"id":1,"extra":[1,2]}""", Rec, outOfRange, "/extra", DecodeLimits(maxTotalItems: 3))
checkFailAllSplits("""{"id":1,"ignored":[1,2]}""", WithSkipped, outOfRange, "/ignored",
  DecodeLimits(maxTotalItems: 3))
checkFailAllSplits("""{"id":1,"extra":[[1]]}""", Rec, outOfRange, "/extra", DecodeLimits(maxDepth: 2))
checkFailAllSplits("""{"id":1,"extra":"\u03bb\u03bb\u03bb\u03bb"}""", Rec, outOfRange, "/extra",
  DecodeLimits(maxStringBytes: 7))
checkFailAllSplits("""{"id":1,"ignored":"\u03bb\u03bb\u03bb\u03bb"}""", WithSkipped, outOfRange, "/ignored",
  DecodeLimits(maxStringBytes: 7))
checkFailAllSplits("[1 2]", seq[int], invalidSyntax, "", DecodeLimits(maxItems: 1))
checkFailAllSplits("[1,2]", seq[int], outOfRange, "", DecodeLimits(maxItems: 1))
checkFailAllSplits("""{"id":1 2}""", Rec, invalidSyntax, "", DecodeLimits(maxItems: 1))

# A second escape may start in the short run after an escape or at a refill.
for n in [0, 1, 7, 8, 9]:
  let gap = repeat("x", n)
  let prefix = "\"\\n" & gap
  checkOkAllSplits(prefix & "\\\"\\\\\\/\\u0000\\tλ\"", string):
    assert it == "\n" & gap & "\"\\/\0\tλ"
  checkFailAllSplits(prefix & "\\z\"", string, invalidSyntax, "")
  checkFailAllSplits(prefix & "\x80\\t\"", string, invalidValue, "")
  checkFailAllSplits(prefix & "\x1f\"", string, invalidSyntax, "")

# Splits inside Unicode escapes immediately before failing tokens.
checkFailAllSplits("""{"name":"λ\uD83C\uDF0D","flag":true,"weight":1xyz}""", WithScalar, invalidSyntax, "/weight")
checkFailAllSplits("""{"extra":{"a":"\uD83C\uDF0D","b":1xyz},"id":1}""", Rec, invalidSyntax, "/extra")
checkFailAllSplits("""{"\u0069gnored":"\uD83C\uDF0D","id":1xyz}""", WithSkipped, invalidSyntax, "/id")

# borrowJsonString shares the same token boundary and NUL/trailing rules.
expectErr(rejected(borrowJsonString("\"ok\"\0")), invalidSyntax, "")
expectErr(rejected(borrowJsonString("\"ok\" {}")), trailingData, "")
expectErr(rejected(borrowJsonString("1xyz")), invalidSyntax, "")
expectErr(rejected(borrowJsonString("1")), wrongType, "")

# Never call finishRead after failure: trap immediately after '}' or ']' so any
# post-failure tail read would raise ioFailure instead of the token/container error.
block:
  for wire in ["""{"id":1xyz} {}""", """{"id":1 2} {}"""]:
    let expectedPath = if wire.contains("xyz"): "/id" else: ""
    let trap = wire.find('}') + 1
    let s = makeStream(wire, step = 1, trapAfter = trap)
    expectErr(rejected(readJson(s, Rec)), invalidSyntax, expectedPath)
    assert s.pos <= trap and s.eofReads == 0

  for wire in ["""{"id":1,"extra":1xyz} {}""", """{"id":1,"extra":{"a":1xyz}} {}"""]:
    let trap = wire.rfind('}') - 2 # right after the first top-level '}'
    let s = makeStream(wire, step = 1, trapAfter = trap)
    expectErr(rejected(readJson(s, Rec)), invalidSyntax, "/extra")
    assert s.pos <= trap and s.eofReads == 0

  let skippedWire = """{"id":1,"ignored":1xyz} {}"""
  let skippedTrap = skippedWire.find('}') + 1
  let ss = makeStream(skippedWire, step = 1, trapAfter = skippedTrap)
  expectErr(rejected(readJson(ss, WithSkipped)), invalidSyntax, "/ignored")
  assert ss.pos <= skippedTrap and ss.eofReads == 0

  let arrWire = "[1xyz] {}"
  let arrTrap = arrWire.find(']') + 1
  let sa = makeStream(arrWire, step = 1, trapAfter = arrTrap)
  expectErr(rejected(readJson(sa, seq[int])), invalidSyntax, "/0")
  assert sa.pos <= arrTrap and sa.eofReads == 0

  let sa2 = makeStream(arrWire, step = 1, trapAfter = arrTrap)
  var acc = 0
  expectErr(rejected(readJsonArray(sa2, int, acc, noop)), invalidSyntax, "/0")
  assert sa2.pos <= arrTrap and sa2.eofReads == 0
