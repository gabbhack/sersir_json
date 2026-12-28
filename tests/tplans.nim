## The compact layout is a hint, never a different JSON grammar.
import checkcalls, std/[assertions, streams, strutils]
import sersir, sersir_json, sersir_json/io, sersir_json/text

# Compare against a scalar oracle for every byte in every lane, including
# false positives after a borrow and high bytes outside the selected run.
proc checkRun(text: openArray[char]; first: int) {.noinline.} =
  var expected = first
  var high = false
  while expected < text.len:
    let c = text[expected]
    if c < ' ' or c == '"' or c == '\\': break
    if c >= '\x80': high = true
    inc expected
  var nonAscii = false
  let stop = scanRun(text, first, nonAscii)
  assert stop == expected and nonAscii == high

for first in 0 .. 15:
  for offset in 0 .. 32:
    for value in 0 .. 255:
      let s = repeat("a", first + offset) & $char(value) & "#] \"\x80" & repeat("x", 32)
      for size in [offset + 1, offset + 5, offset + 37]:
        checkRun(s.toOpenArray(0, first + size - 1), first)

func zero(n: int): bool = n == 0
var reported {.threadvar.}: string
proc report(key: string) = reported = key

type
  Header {.flattenable.} = object
    id {.aliases("old/~").}: int
    title {.renamed("a\"b\\c\t\n\b\f\r\x1fλ").}: string
  ItemOut {.serialize.} = object
    first {.skipSerializeIf(zero).}: int
    header {.flatten.}: Header
    ignored: bool
    last {.skipSerializeIf(zero).}: int
  ItemIn {.deserialize.} = object
    first {.defaultValue: 0.}: int
    header {.flatten.}: Header
    ignored {.skipDeserializing.}: bool
    last {.defaultValue: 0.}: int
  Tiny {.serde.} = object
    id: int
    ok: bool
  Strict {.serde(denyUnknownFields).} = object
    id: int
  Observed {.serde(onUnknownKeys(report)).} = object
    id: int
  Invalid {.serialize.} = object
    bad {.renamed("\x80"), skipSerializeIf(zero).}: int

let item = ItemOut(header: Header(id: 7, title: "Ada"))
let compact = """{"id":7,"a\"b\\c\t\n\b\f\r\u001fλ":"Ada","ignored":false}"""
assert must(toJson(item)) == compact
assert must(toJson(Invalid())) == "{}"
assert rejected(toJson(Invalid(bad: 1))).kind == invalidValue
for first in [0, 1]:
  for last in [0, 1]:
    let x = ItemOut(first: first, header: item.header, last: last)
    let text = must(toJson(x))
    let output = newStringStream()
    assert must(writeJson(output, x)) == text.len and output.data == text
    let back = must(fromJson(text, ItemIn))
    assert back.first == first and back.header.title == "Ada" and back.last == last
    assert must(readJson(newStringStream(text), ItemIn)).header.id == 7
let alias = compact.replace("\"id\":7", "\"old\\u002f~\":7")
let fromAlias = must(fromJson(alias, ItemIn))
assert must(toJson(ItemOut(first: fromAlias.first, header: fromAlias.header, ignored: fromAlias.ignored,
    last: fromAlias.last))) == compact
let twice = compact.replace("\"id\":7", "\"id\":7,\"old/~\":2")
assert rejected(fromJson(twice, ItemIn)).path == "/old~1~0"
assert rejected(readJson(newStringStream(twice), ItemIn)).kind == duplicateField

# Both slots are filled in the tiny perfect hash. A miss can never be
# accepted, even when it hashes to a known candidate of the same length.
for text in ["""{"id":7,"ok":true}""", """{ "ok":true, "id" : 7 }""",
    """{"iD":0,"":false,"\u0069d":7,"ok":true}""", """{"id":7,"other":[],"ok":true}"""]:
  assert must(fromJson(text, Tiny)).id == 7 and must(readJson(newStringStream(text), Tiny)).ok
  assert must(fromJsonView(text, Tiny)).ok
assert rejected(fromJson("""{"id":7,"ok":true,"id":1}""", Tiny)).kind == duplicateField
# Resume prediction after an escaped hit and a skipped value. Both the
# lookup path and the predicted path must account for each item exactly once.
let mixed = """{"\u0069d":7,"extra/~":[1],"ok":true}"""
let mixedLimits = DecodeLimits(maxItems: 3, maxTotalItems: 4)
assert must(fromJson(mixed, Tiny, mixedLimits)).ok
assert rejected(fromJson(mixed, Tiny, DecodeLimits(maxTotalItems: 3))).kind == outOfRange
assert rejected(fromJson(mixed.replace("true", "null"), Tiny)).path == "/ok"
let wrong = """{"id":7,"bad\u002f~":[0,],"ok":true}"""
assert rejected(fromJson(wrong, Tiny)).path == "/bad~1~0"

let valid = """{"id":7,"ok":true}"""
let indented = "{\"id\":7,\r\n \t\"ok\": true}"
when declared(expectedKey) and not defined(sersirNoKeyHint):
  # A miss, even at the edge of a refill, must not advance the cursor.
  let names = ["id", "ok"]
  let key = ",\r\n \t\"ok\":"
  var pos = 1
  for n in 1 ..< key.len:
    assert must(expectedKey(key.toOpenArray(0, n - 1), pos, 2, names, spellingHint(1))) == false and pos == 1
  assert must(expectedKey(key, pos, 2, names, spellingHint(0))) == false and pos == 1
  assert rejected(expectedKey(key, pos, 1, names, spellingHint(1))).kind == outOfRange and pos == 1
  assert must(expectedKey(key, pos, 2, names, spellingHint(1))) and pos == key.len
  for unsafe in ["", "a/b", "é", "a\"b", "\\n"]:
    var cursor = 0
    let text = "\"" & unsafe & "\":"
    assert not must(expectedKey(text, cursor, 10, [unsafe], spellingHint(0)))
    assert cursor == 0
for gap in ["\v", "\f", "\x00", "\x1f"]:
  let bad = indented.replace("\t", gap)
  assert rejected(fromJson(bad, Tiny)).kind in {wrongType, invalidSyntax}
  assert rejected(readJson(newStringStream(bad), Tiny)).kind in {wrongType, invalidSyntax}
let exact = DecodeLimits(maxItems: 2, maxTotalItems: 2, maxStringBytes: 2)
for limits in [DecodeLimits(maxItems: 1), DecodeLimits(maxTotalItems: 1), DecodeLimits(maxStringBytes: 1)]:
  assert rejected(fromJson(valid, Tiny, limits)).kind == outOfRange
  assert rejected(readJson(newStringStream(valid), Tiny, limits)).kind == outOfRange

# The key, colon or failing value can cross different refills. A lazy error
# path must still use the original decoded key and escape it exactly once.
for key in ["long-unknown-name/~", "escaped\\u002fname~", repeat("m", 5000) & "/~"]:
  let decoded = key.replace("\\u002f", "/")
  let path = "/" & decoded.replace("~", "~0").replace("/", "~1")
  let start = "{\"" & key & "\""
  let bad = start & ": [\"" & repeat("x", 5000) & "\",]}"
  assert rejected(fromJson(bad, Tiny)).path == path
  for n in [0, 1, 2, 20, 4094, 4095]:
    let err = rejected(readJson(newStringStream(repeat(" ", n) & bad), Tiny))
    assert err.kind == invalidSyntax and err.path == path
  assert rejected(readJson(newStringStream(start & " 0}"), Tiny)).path == ""
  let good = start & ":[1],\"id\":1}"
  assert rejected(fromJson(good, Strict)).path == path
  assert rejected(readJson(newStringStream(good), Strict)).path == path
  assert must(fromJson(good, Observed)).id == 1 and reported == decoded
  reported = ""
  assert must(readJson(newStringStream(good), Observed)).id == 1 and reported == decoded
  let small = DecodeLimits(maxTotalItems: 1)
  assert rejected(fromJson(good, Tiny, small)).path == path
  assert rejected(readJson(newStringStream(good), Tiny, small)).path == path

# An internal tag is not in the payload's spelling table, but it is not an
# ignorable unknown either. Keep checking for a repeated, even escaped tag.
type Tagged {.serde(tag("type"), renameAll(CamelCase)).} = object
  case
  of Circle: radius: int
  of Point: discard

let duplicateTag = """{"type":"circle","radius":10,"other":[],"\u0074ype":"point"}"""
assert rejected(fromJson(duplicateTag, Tagged)).kind == duplicateField
assert rejected(readJson(newStringStream(duplicateTag), Tagged)).path == "/type"

# Include every possible split of a predicted ASCII key, its colon and the
# following value. A speculative comparison must not read stale refill bytes.
for text in [valid, indented]:
  assert must(fromJson(text, Tiny, exact)).ok
  for prefix in 4096 - text.len .. 4096:
    let back = must(readJson(newStringStream(repeat(" ", prefix) & text), Tiny, exact))
    assert back.id == 7 and back.ok

# R5: Escaped keys across stack-buffer (<=512) and overflow (>512) sizes,
# including 2/3/4-byte Unicode escapes and surrogate pairs, on buffer and stream.
type UnicodeKeys {.serde.} = object
  accent {.renamed("caf\xc3\xa9").}: int
  snow {.renamed("\xe2\x98\x83").}: int
  grin {.renamed("\xf0\x9f\x98\x80").}: int

let uniWire = """{"caf\u00e9":1,"\u2603":2,"\uD83D\uDE00":3}"""
let uniBuf = must(fromJson(uniWire, UnicodeKeys))
assert uniBuf.accent == 1 and uniBuf.snow == 2 and uniBuf.grin == 3
let uniStream = must(readJson(newStringStream(uniWire), UnicodeKeys))
assert uniStream.accent == 1 and uniStream.snow == 2 and uniStream.grin == 3

for rawKey in [repeat("u", 600) & "\\u002f~", "\\u0075" & repeat("u", 600) & "\\u002f~",
    "\\u00e9\\u2603\\uD83D\\uDE00\\u002f~"]:
  let decKey = rawKey.replace("\\u002f", "/").replace("\\u0075", "u")
    .replace("\\u00e9", "\xc3\xa9").replace("\\u2603", "\xe2\x98\x83").replace("\\uD83D\\uDE00", "\xf0\x9f\x98\x80")
  let escPath = "/" & decKey.replace("~", "~0").replace("/", "~1")
  let okWire = "{\"" & rawKey & "\":[1,2],\"id\":7,\"ok\":true}"
  assert must(fromJson(okWire, Tiny)).id == 7
  assert must(readJson(newStringStream(okWire), Tiny)).ok
  assert rejected(fromJson(okWire, Strict)).path == escPath
  assert rejected(readJson(newStringStream(okWire), Strict)).path == escPath
  let obsWire = "{\"" & rawKey & "\":[1,2],\"id\":7}"
  reported = ""
  assert must(fromJson(obsWire, Observed)).id == 7 and reported == decKey
  reported = ""
  assert must(readJson(newStringStream(obsWire), Observed)).id == 7 and reported == decKey
  let failWire = "{\"" & rawKey & "\":[1,],\"id\":7,\"ok\":true}"
  assert rejected(fromJson(failWire, Tiny)).path == escPath
  assert rejected(readJson(newStringStream(failWire), Tiny)).path == escPath

# R8: >512-byte known keys (516-byte ASCII & 515-byte surrogate pair crossing 512B)
# with plain, escaped, out-of-order, and duplicate spellings.
const LongKey516 =
  "k0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdefend"
assert LongKey516.len == 516
const LongSurrogate515 =
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\xf0\x9f\x98\x80z"
assert LongSurrogate515.len == 515
type LongKnown {.serde.} = object
  value {.renamed("k0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdefend").}: int
  grin {.renamed("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\xf0\x9f\x98\x80z").}: int
  extra: int

let longPlain = "{\"" & LongKey516 & "\":42,\"" & LongSurrogate515 & "\":7,\"extra\":9}"
assert must(fromJson(longPlain, LongKnown)).value == 42
assert must(readJson(newStringStream(longPlain), LongKnown)).grin == 7
let longEsc = "{\"extra\":9,\"" & repeat("a", 510) & "\\uD83D\\uDE00z\":7,\"\\u006b" & LongKey516[1 .. ^1] & "\":42}"
let longEscBuf = must(fromJson(longEsc, LongKnown))
assert longEscBuf.value == 42 and longEscBuf.grin == 7 and longEscBuf.extra == 9
let longEscStream = must(readJson(newStringStream(longEsc), LongKnown))
assert longEscStream.value == 42 and longEscStream.grin == 7 and longEscStream.extra == 9
let longDup = "{\"" & LongKey516 & "\":1,\"\\u006b" & LongKey516[1 .. ^1] & "\":2,\"" & LongSurrogate515 & "\":7,\"extra\":9}"
assert rejected(fromJson(longDup, LongKnown)).kind == duplicateField
assert rejected(readJson(newStringStream(longDup), LongKnown)).kind == duplicateField
let surDup = "{\"" & LongKey516 & "\":1,\"" & LongSurrogate515 & "\":7,\"" & repeat("a", 510) & "\\uD83D\\uDE00z\":8,\"extra\":9}"
assert rejected(fromJson(surDup, LongKnown)).kind == duplicateField
assert rejected(readJson(newStringStream(surDup), LongKnown)).kind == duplicateField
assert rejected(fromJson(longEsc, LongKnown, DecodeLimits(maxStringBytes: 514))).kind == outOfRange
assert rejected(readJson(newStringStream(longEsc), LongKnown, DecodeLimits(maxStringBytes: 514))).kind == outOfRange
