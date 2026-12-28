import checkcalls
import std/[assertions, streams, strutils, opt]
import sersir
import sersir_json
import sersir_json/io

from entry import Entry

proc produce(n: var int): Entry {.raises: SerdeFailure.} =
  inc n
  result = Entry(id: uint32(n), name: "\"Ada\"\nλ", weight: 1.25'f32)
proc collect(sum: var int; item: sink Entry) {.raises: SerdeFailure.} =
  assert item.name == "\"Ada\"\nλ" and item.weight == 1.25'f32 and item.notes.isNone
  sum += int(item.id)
var n = 0
let stream = newStringStream()
let count = must(writeJsonArray(stream, 500, n, produce))
assert count == stream.data.len and n == 500
var total = 0
let parsed = must(readJsonArray(newStringStream(stream.data), Entry, total, collect))
assert parsed == 500 and total == 125250
let text = repeat("λ", 10000)
let row = Entry(id: 1, name: text, weight: 2'f32, notes: some("a"))
let output = newStringStream()
assert must(writeJson(output, row)) == output.data.len
assert output.data == must(toJson(row))
assert must(readJson(newStringStream(output.data), Entry)).name == text
assert must(readJson(newStringStream("null"), Opt[int])).isNone
assert rejected(readJson(newStringStream("1\0"), int)).kind == invalidSyntax
assert rejected(readJson(newStringStream("true []"), bool)).kind == trailingData
assert rejected(readJson(newStringStream("\"x\""), TextSpan)).kind == unsupportedValue

# A successful short read is not EOF. Split escapes and multi-byte characters.
type Tiny = ref object of StreamObj
  bytes: string
  pos: int
proc tinyRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  let src: nil Tiny = Tiny(s)
  if src == nil: raise IOError
  if src.pos == src.bytes.len: return 0
  buffer[part.a] = src.bytes[src.pos]
  inc src.pos
  result = 1
proc oneByte(text: sink string): Stream = Tiny(bytes: text, readDataStrImpl: tinyRead)

type
  BadWrite = enum noValue, dangling, second, openArrayValue, openObject, missingChild
  Incomplete = object
    kind: BadWrite

proc serialize[S: Serializer](s: var S; x: Incomplete) {.raises: SerdeFailure.} =
  case x.kind
  of noValue: discard
  of dangling: s.writePresence(true)
  of second:
    s.writeBool(true)
    s.writeBool(false)
  of openArrayValue: s.beginSeq(0)
  of openObject: s.beginRecord(0)
  of missingChild:
    s.beginSeq(1)
    s.writeElement(ElementPosition(0))
    s.endSeq()

for kind in [noValue, dangling, second, openArrayValue, openObject, missingChild]:
  let item = Incomplete(kind: kind)
  assert rejected(toJson(item)).kind == invalidValue
  let dest = newStringStream()
  assert rejected(writeJson(dest, item)).kind == invalidValue and dest.data.len == 0
  var reused = "old contents"
  try:
    toJsonInto(reused, item)
    panic "expected incomplete JSON write to fail"
  except SerdeFailure as failure:
    assert diagnostic(failure).kind == invalidValue and reused.len == 0

let split = """{"notes":null,"weight":1.25e1,"extra":[{"k":1e99999}],"id":12,"name":"λ\ud83c\udf0d"}"""
let one = must(readJson(oneByte(split), Entry))
assert one.name == "λ🌍" and one.weight == 12.5'f32 and one.id == 12
let bad = rejected(readJson(oneByte("""[{"name":"\uD800"}]"""), seq[Entry]))
assert bad.path == "/0/name" and bad.kind == invalidSyntax

# Compare addresses only. The callback never retains a slice of the token.
type Probe = object
  address: uint
  count: int
  first: char
proc inspect(chars: openArray[char]): Probe {.raises: SerdeFailure.} =
  if chars.len == 0: reject(invalidValue, "empty text")
  result = Probe(address: cast[uint](addr chars[0]), count: chars.len, first: chars[0])
proc deserialize*[D: Deserializer](d: var D; t: typedesc[Probe]): Probe {.untyped, raises: SerdeFailure.} =
  when not compiles(d.applyChars(inspect)): {.error: "expected scoped stream text".}
  result = d.readChars(inspect)
let consecutive = "[\"" & repeat("a", 5000) & "\",\"" & repeat("b", 5000) & "\"]"
let probes = must(readJson(newStringStream(consecutive), seq[Probe]))
assert probes[0].count == 5000 and probes[0].first == 'a' and probes[1].first == 'b'
assert probes[0].address == probes[1].address
let decoded = must(readJson(oneByte("""["\u0061\uD83C\uDF0D","x"]"""), seq[Probe]))
assert decoded[0].count == 5 and decoded[0].first == 'a' and decoded[1].count == 1
let empty = rejected(readJson(oneByte("""["ok",""]"""), seq[Probe]))
assert empty.kind == invalidValue and empty.path == "/1"
let capped = rejected(readJson(oneByte("""["\u03bb"]"""), seq[Probe], DecodeLimits(maxStringBytes: 1)))
assert capped.kind == outOfRange and capped.path == "/0"

proc sum(n: var int; item: sink int) {.raises: SerdeFailure.} =
  if item == 9: reject(invalidValue, "nine")
  n += item
var acc = 0
let denied = rejected(readJsonArray(oneByte("[3,9,1]"), int, acc, sum))
assert denied.path == "/1" and denied.message == "nine" and acc == 3
assert rejected(readJsonArray(oneByte("[] true"), int, acc, sum)).kind == trailingData
assert must(readJsonArray(oneByte("[]"), int, acc, sum)) == 0
discard rejected(readJsonArray(oneByte("[3,]"), int, acc, sum))
discard rejected(writeJsonArray(newStringStream(), -1, n, produce))
proc badRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  raise IOError
proc badWrite(s: Stream; data: pointer; count: int) {.nimcall, raises, tags: [WriteIOEffect].} =
  raise IOError
let failed = Tiny(readDataStrImpl: badRead, writeDataImpl: badWrite)
assert rejected(readJson(failed, int)).kind == ioFailure
assert rejected(writeJson(failed, "abcd")).kind == ioFailure
assert rejected(readJson(Tiny(), int)).kind == ioFailure
assert rejected(writeJson(Tiny(), 1)).kind == ioFailure
let original = "[\"word\",\"other\"]"
try:
  let doc = fromJsonBorrowed(original, seq[TextSpan])
  let s = newStringStream()
  assert must(writeJson(s, doc)) == original.len and s.data == original
except SerdeFailure as failure: panic diagnostic(failure).message

# A producer can fail after a full chunk was sent. Never finish the array
# on this path and never undo a callback or a write that already succeeded.
proc stop(i: var int): string {.raises: SerdeFailure.} =
  if i == 1: reject(invalidValue, "producer stopped")
  inc i
  result = repeat("a", 5000)

let prefix = newStringStream()
var sent = 0
let stopped = rejected(writeJsonArray(prefix, 3, sent, stop))
assert stopped.kind == invalidValue and stopped.path == "/1" and stopped.message == "producer stopped"
assert sent == 1 and prefix.data == "[\"" & repeat("a", 4094)
let tail = rejected(readJsonArray(oneByte("[4] false"), int, acc, sum))
assert tail.kind == trailingData and tail.path == "" and acc == 10
let flush = rejected(writeJsonArray(failed, 0, n, produce))
assert flush.kind == ioFailure and flush.path == ""

# A wildcard in client scope supplies no evidence about the stream reader.
template consumesPresence(args: varargs[untyped]): bool = false
type
  Base = ref object of RootObj
  Chain {.serde(transparent).} = ref object of Base
    next: Opt[Chain]
assert rejected(readJson(oneByte("1"), Chain)).kind == unsupportedValue
assert must(readJson(oneByte("null"), Chain)).next.isNone
