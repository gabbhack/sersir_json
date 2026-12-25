import checkcalls
import sersir_json
## The read-only slices point at the caller's storage, including inline strings.
import sersir
import std/[assertions, opt]

type Color = enum red, blue

type
  Entry[T] {.serde.} = object
    name: T
    id: int
    tags: seq[Opt[T]]
  Packet[T] {.serde.} = object
    payload: T
    id: int
  Mixed {.serde.} = object
    label: TextSpan
    escaped: string
    color: Color
proc checkJson() =
  var text = """{"tags":["hi","",null],"id":9,"name":"hello"}"""
  text.add ' '
  block:
    try:
      let doc = fromJsonBorrowed(text, Entry[TextSpan])
      let name = doc[doc.value.name]
      assert name == "hello"
      assert cast[uint](addr name[0]) == cast[uint](readRawData(text, 38))
      let hi = doc[doc.value.tags[0].get(default(TextSpan))]
      assert hi == "hi"
      assert cast[uint](addr hi[0]) == cast[uint](readRawData(text, 10))
      assert doc[doc.value.tags[1].get(default(TextSpan))].len == 0
      assert doc.value.tags[2].isNone
      assert must(toJson(name)) == "\"hello\""
      assert must(toJson(doc)) == """{"name":"hello","id":9,"tags":["hi","",null]}"""
      let detached = rejected(toJson(doc.value))
      assert detached.kind == unsupportedValue and detached.path == "/name"
    except SerdeFailure as failure: panic diagnostic(failure).message
  text.add ' ' # the borrow has ended
  let mixed = """{"\u006cabel":"λ","escaped":"a\tb","color":"r\u0065d","ignored":{"a\nb":["\t"]}}"""
  try:
    let doc = fromJsonBorrowed(mixed, Mixed)
    assert doc[doc.value.label] == "λ" and doc.value.label.len == 2
    assert doc.value.escaped == "a\tb" and doc.value.color == red
    assert must(toJson(doc)) == """{"label":"λ","escaped":"a\tb","color":"red"}"""
  except SerdeFailure as failure: panic diagnostic(failure).message
  let row = """{"name":"x","id":1,"tags":[null,"m\tn"]}"""
  let bad = rejected(fromJsonBorrowed(row, Entry[TextSpan]))
  assert bad.kind == unsupportedValue and bad.path == "/tags/1"
  let badSkip = """{"name":"x","id":1,"tags":[],"unknown":{"key":"\q"}}"""
  assert rejected(fromJsonBorrowed(badSkip, Entry[TextSpan])).kind == invalidSyntax
  assert rejected(fromJsonBorrowed("\"ok\"0", TextSpan)).kind == trailingData
  assert rejected(fromJsonBorrowed("\"\xFF\"", TextSpan)).kind == invalidValue
  discard must(fromJsonBorrowed("\"red\"", Color))
  assert rejected(fromJsonView("\"x\"", TextSpan)).kind == unsupportedValue
  assert rejected(fromJson("\"x\"", TextSpan)).kind == unsupportedValue
  assert rejected(fromJsonBorrowed("[1,2]", ByteSpan)).kind == unsupportedValue

proc checkDirect() {.raises: SerdeFailure.} =
  let input = " \"yes\" "
  let chars = borrowJsonString(input)
  assert chars == "yes"
  assert cast[uint](addr chars[0]) == cast[uint](readRawData(input, 2))
  try:
    let doc = fromJsonBorrowed(input, TextSpan)
    let small = doc[doc.value]
    assert cast[uint](addr small[0]) == cast[uint](addr chars[0])
  except SerdeFailure as failure: panic diagnostic(failure).message
  let buf = ['-', '"', 'x', '"', '-']
  let sub = buf.toOpenArray(1, 3)
  assert cast[uint](addr borrowJsonString(sub)[0]) == cast[uint](addr buf[2])
  assert borrowJsonString("\"\"").len == 0
  let raw = "x\x00\t\n\b\f\r\x1f\"\\λ"
  assert must(toJson(raw.toOpenArray())) == "\"x\\u0000\\t\\n\\b\\f\\r\\u001f\\\"\\\\λ\""
  let invalid = "\xFF"
  assert rejected(toJson(invalid.toOpenArray())).kind == invalidValue
  let borrowed = Packet[openArray[char]](payload: chars, id: 2)
  assert must(toJson(borrowed)) == """{"payload":"yes","id":2}"""
  try:
    discard borrowJsonString("\"a\\tb\"")
    assert false
  except SerdeFailure as e:
    assert e.diagnostic.kind == unsupportedValue
  for s in ["\"a\" 0", "\"\\q\"", "true", "\"\xFF\""]:
    try:
      discard borrowJsonString(s)
      assert false
    except SerdeFailure: discard

proc checkBytes() =
  let raw = [0'u8, 128, 255]
  let row = Packet[openArray[byte]](payload: raw, id: 7)
  assert must(toJson(row)) == """{"payload":[0,128,255],"id":7}"""
  assert must(fromJson("[0,128, 255]", seq[byte])) == @[0'u8, 128, 255]
  for s in ["[0,256]", "[0,-1]"]:
    let e = rejected(fromJson(s, seq[byte]))
    assert e.kind == outOfRange and e.path == "/1"

# A field hook can consume bytes without owning or returning them.
# Retain only the numeric address for comparison; never dereference it.
proc textStart(text: openArray[char]): uint {.raises: SerdeFailure.} =
  if text.len == 0: reject(invalidValue, "empty text")
  if text == "a\nb": return 1'u
  result = cast[uint](addr text[0])
proc byteStart(bytes: openArray[byte]): uint {.raises: SerdeFailure.} =
  if bytes.len == 0: reject(invalidValue, "empty bytes")
  if bytes == [0'u8, 255]: return 1'u
  result = cast[uint](addr bytes[0])
type
  TextHook = object
  ByteHook = object
proc deserialize[D: Deserializer](d: var D; t: typedesc[uint]; c: typedesc[TextHook]): uint {.raises: SerdeFailure.} =
  d.readChars(textStart)
proc deserialize[D: Deserializer](d: var D; t: typedesc[uint]; c: typedesc[ByteHook]): uint {.raises: SerdeFailure.} =
  d.readByteSlice(byteStart)

type
  TextProbe {.deserialize.} = object
    start {.with(TextHook).}: uint
    id: int
  ByteProbe {.deserialize.} = object
    start {.with(ByteHook).}: uint
    id: int
proc checkHooks() =
  var text = """{"start":"sample","id":7}"""
  text.add ' '
  let start = cast[uint](readRawData(text, 10))
  assert must(fromJsonView(text, TextProbe)).start == start
  try:
    let doc = fromJsonBorrowed(text, TextProbe)
    assert doc.value.start == start and doc.value.id == 7
  except SerdeFailure as failure: panic diagnostic(failure).message
  let escaped = """{"start":"a\nb","id":7}"""
  assert must(fromJsonView(escaped, TextProbe)).start == 1
  assert must(fromJson(escaped, TextProbe)).start == 1
  let bad = rejected(fromJsonView("""{"start":"","id":7}""", TextProbe))
  assert bad.kind == invalidValue and bad.path == "/start"
  assert must(fromJson("""{"start":[0,255],"id":9}""", ByteProbe)).start == 1

checkJson()
try: checkDirect()
except SerdeFailure as e: assert false, e.msg
checkBytes()
checkHooks()
