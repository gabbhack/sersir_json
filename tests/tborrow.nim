import sersir_json
## The read-only slices point at the caller's storage, including inline strings.
import sersir/derive
import std/[assertions, result, opt]

type Color = enum red, blue

serde:
  type
    Entry[T] = object
      name: T
      id: int
      tags: seq[Opt[T]]
    Packet[T] = object
      payload: T
      id: int
    Mixed = object
      label: TextSpan
      escaped: string
      color: Color

proc checkJson() =
  var text = """{"tags":["hi","",null],"id":9,"name":"hello"}"""
  text.add ' '
  block:
    case fromJsonBorrowed(text, Entry[TextSpan])
    of Ok(doc):
      let name = doc[doc.value.name]
      assert name == "hello"
      assert cast[uint](addr name[0]) == cast[uint](readRawData(text, 38))
      let hi = doc[doc.value.tags[0].get(default(TextSpan))]
      assert hi == "hi"
      assert cast[uint](addr hi[0]) == cast[uint](readRawData(text, 10))
      assert doc[doc.value.tags[1].get(default(TextSpan))].len == 0
      assert doc.value.tags[2].isNone
      assert toJson(name).get("") == "\"hello\""
      assert toJson(doc).get("") == """{"name":"hello","id":9,"tags":["hi","",null]}"""
      let detached = toJson(doc.value).error(default(SerdeError))
      assert detached.kind == unsupportedValue and detached.path == "/name"
    of Err(e): assert false, e.message
  text.add ' '   # the borrow has ended
  let mixed = """{"\u006cabel":"λ","escaped":"a\tb","color":"r\u0065d","ignored":{"a\nb":["\t"]}}"""
  case fromJsonBorrowed(mixed, Mixed)
  of Ok(doc):
    assert doc[doc.value.label] == "λ" and doc.value.label.len == 2
    assert doc.value.escaped == "a\tb" and doc.value.color == red
    assert toJson(doc).get("") == """{"label":"λ","escaped":"a\tb","color":"red"}"""
  of Err(e): assert false, e.message
  let row = """{"name":"x","id":1,"tags":[null,"m\tn"]}"""
  let bad = fromJsonBorrowed(row, Entry[TextSpan]).error(default(SerdeError))
  assert bad.kind == unsupportedValue and bad.path == "/tags/1"
  let badSkip = """{"name":"x","id":1,"tags":[],"unknown":{"key":"\q"}}"""
  assert fromJsonBorrowed(badSkip, Entry[TextSpan]).error(default(SerdeError)).kind == invalidSyntax
  assert fromJsonBorrowed("\"ok\"0", TextSpan).error(default(SerdeError)).kind == trailingData
  assert fromJsonBorrowed("\"\xFF\"", TextSpan).error(default(SerdeError)).kind == invalidValue
  assert fromJsonBorrowed("\"red\"", Color).isOk
  assert fromJsonView("\"x\"", TextSpan).error(default(SerdeError)).kind == unsupportedValue
  assert fromJson("\"x\"", TextSpan).error(default(SerdeError)).kind == unsupportedValue
  assert fromJsonBorrowed("[1,2]", ByteSpan).error(default(SerdeError)).kind == unsupportedValue

proc checkDirect() {.raises: SerdeFailure.} =
  let input = " \"yes\" "
  let chars = borrowJsonString(input)
  assert chars == "yes"
  assert cast[uint](addr chars[0]) == cast[uint](readRawData(input, 2))
  case fromJsonBorrowed(input, TextSpan)
  of Ok(doc):
    let small = doc[doc.value]
    assert cast[uint](addr small[0]) == cast[uint](addr chars[0])
  of Err(e): assert false, e.message
  let buf = ['-', '"', 'x', '"', '-']
  let sub = buf.toOpenArray(1, 3)
  assert cast[uint](addr borrowJsonString(sub)[0]) == cast[uint](addr buf[2])
  assert borrowJsonString("\"\"").len == 0
  let raw = "x\x00\t\n\b\f\r\x1f\"\\λ"
  assert toJson(raw.toOpenArray()).get("") == "\"x\\u0000\\t\\n\\b\\f\\r\\u001f\\\"\\\\λ\""
  let invalid = "\xFF"
  assert toJson(invalid.toOpenArray()).error(default(SerdeError)).kind == invalidValue
  let borrowed = Packet[openArray[char]](payload: chars, id: 2)
  assert toJson(borrowed).get("") == """{"payload":"yes","id":2}"""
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
  assert toJson(row).get("") == """{"payload":[0,128,255],"id":7}"""
  assert fromJson("[0,128, 255]", seq[byte]).get(@[]) == @[0'u8, 128, 255]
  for s in ["[0,256]", "[0,-1]"]:
    let e = fromJson(s, seq[byte]).error(default(SerdeError))
    assert e.kind == outOfRange and e.path == "/1"

# deser#21: a field hook can consume bytes without owning or returning them.
# Retain only the numeric address for comparison; never dereference it.
proc textStart(text: openArray[char]): uint {.raises: SerdeFailure.} =
  if text.len == 0: reject(invalidValue, "empty text")
  if text == "a\nb": return 1'u
  result = cast[uint](addr text[0])
proc byteStart(bytes: openArray[byte]): uint {.raises: SerdeFailure.} =
  if bytes.len == 0: reject(invalidValue, "empty bytes")
  if bytes == [0'u8, 255]: return 1'u
  result = cast[uint](addr bytes[0])
proc textHook[D: Deserializer](d: var D): uint {.raises: SerdeFailure.} = d.readChars(textStart)
proc byteHook[D: Deserializer](d: var D): uint {.raises: SerdeFailure.} = d.readByteSlice(byteStart)

serde:
  type
    TextProbe = object
      start {.deserializeWith(textHook).}: uint
      id: int
    ByteProbe = object
      start {.deserializeWith(byteHook).}: uint
      id: int

proc checkHooks() =
  var text = """{"start":"sample","id":7}"""
  text.add ' '
  let start = cast[uint](readRawData(text, 10))
  assert fromJsonView(text, TextProbe).get(default(TextProbe)).start == start
  case fromJsonBorrowed(text, TextProbe)
  of Ok(doc): assert doc.value.start == start and doc.value.id == 7
  of Err(e): assert false, e.message
  let escaped = """{"start":"a\nb","id":7}"""
  assert fromJsonView(escaped, TextProbe).get(default(TextProbe)).start == 1
  assert fromJson(escaped, TextProbe).get(default(TextProbe)).start == 1
  let bad = fromJsonView("""{"start":"","id":7}""", TextProbe).error(default(SerdeError))
  assert bad.kind == invalidValue and bad.path == "/start"
  assert fromJson("""{"start":[0,255],"id":9}""", ByteProbe).get(default(ByteProbe)).start == 1

checkJson()
try: checkDirect()
except SerdeFailure as e: assert false, e.msg
checkBytes()
checkHooks()
