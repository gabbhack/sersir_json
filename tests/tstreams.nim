import std/[assertions, result, streams, strutils, opt]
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
let count = writeJsonArray(stream, 500, n, produce)
assert count.get(-1) == stream.data.len and n == 500
var total = 0
let parsed = readJsonArray(newStringStream(stream.data), Entry, total, collect)
assert parsed.get(-1) == 500 and total == 125250
let text = repeat("λ", 10000)
let row = Entry(id: 1, name: text, weight: 2'f32, notes: some("a"))
let output = newStringStream()
assert writeJson(output, row).get(-1) == output.data.len
assert output.data == toJson(row).get("")
assert readJson(newStringStream(output.data), Entry).get(default(Entry)).name == text
assert readJson(newStringStream("null"), Opt[int]).get(some(1)).isNone
assert readJson(newStringStream("1\0"), int).error(default(SerdeError)).kind == invalidSyntax
assert readJson(newStringStream("true []"), bool).error(default(SerdeError)).kind == trailingData
assert readJson(newStringStream("\"x\""), TextSpan).error(default(SerdeError)).kind == unsupportedValue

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
let split = """{"notes":null,"weight":1.25e1,"extra":[{"k":1e99999}],"id":12,"name":"λ\ud83c\udf0d"}"""
let one = readJson(oneByte(split), Entry).get(default(Entry))
assert one.name == "λ🌍" and one.weight == 12.5'f32 and one.id == 12
let bad = readJson(oneByte("""[{"name":"\uD800"}]"""), seq[Entry]).error(default(SerdeError))
assert bad.path == "/0/name" and bad.kind == invalidSyntax

proc sum(n: var int; item: sink int) {.raises: SerdeFailure.} =
  if item == 9: reject(invalidValue, "nine")
  n += item
var acc = 0
let denied = readJsonArray(oneByte("[3,9,1]"), int, acc, sum).error(default(SerdeError))
assert denied.path == "/1" and denied.message == "nine" and acc == 3
assert readJsonArray(oneByte("[] true"), int, acc, sum).error(default(SerdeError)).kind == trailingData
assert readJsonArray(oneByte("[]"), int, acc, sum).get(-1) == 0
assert readJsonArray(oneByte("[3,]"), int, acc, sum).isErr
assert writeJsonArray(newStringStream(), -1, n, produce).isErr
proc badRead(s: Stream; buffer: var string; part: Slice[int]): int {.nimcall, raises, tags: [ReadIOEffect].} =
  raise IOError
proc badWrite(s: Stream; data: pointer; count: int) {.nimcall, raises, tags: [WriteIOEffect].} =
  raise IOError
let failed = Tiny(readDataStrImpl: badRead, writeDataImpl: badWrite)
assert readJson(failed, int).error(default(SerdeError)).kind == ioFailure
assert writeJson(failed, "abcd").error(default(SerdeError)).kind == ioFailure
assert readJson(Tiny(), int).error(default(SerdeError)).kind == ioFailure
assert writeJson(Tiny(), 1).error(default(SerdeError)).kind == ioFailure
let original = "[\"word\",\"other\"]"
case fromJsonBorrowed(original, seq[TextSpan])
of Ok(doc):
  let s = newStringStream()
  assert writeJson(s, doc).get(-1) == original.len and s.data == original
of Err(e): assert false, e.message
