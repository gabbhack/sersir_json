## One budget across fields, streams, views, borrowed input and skipped values.
import checkcalls, std/[assertions, streams, strutils]
import sersir, sersir_json, sersir_json/io

template limited(call: untyped; expected = "") {.untyped.} =
  block:
    let e = rejected(call)
    assert e.kind == outOfRange and e.path == expected and e.message.len > 0

type Row {.serde.} = object
  x: string
let wire = """{"x":"é","y":[1,2]}"""
let exact = DecodeLimits(maxDepth: 2, maxItems: 2, maxTotalItems: 4, maxStringBytes: 2, maxInputBytes: wire.len)
assert must(fromJson(wire, Row, exact)).x == "é"
assert must(readJson(newStringStream(wire), Row, exact)).x == "é"
limited(fromJson(wire, Row, DecodeLimits(maxInputBytes: wire.len - 1)))
limited(fromJson(wire, Row, DecodeLimits(maxItems: 1)))
limited(fromJson(wire, Row, DecodeLimits(maxTotalItems: 3)), "/y")
limited(fromJson(wire, Row, DecodeLimits(maxDepth: 1)), "/y")
limited(fromJson(wire, Row, DecodeLimits(maxStringBytes: 1)), "/x")
limited(fromJson(wire, Row, DecodeLimits(maxStringBytes: 0)))
limited(fromJson("[[]]", seq[seq[int]], DecodeLimits(maxDepth: 1)), "/0")
assert rejected(fromJson("0", int, DecodeLimits(maxDepth: -1))).kind == invalidValue
let flat = DecodeLimits(maxDepth: 0)
for text in ["garbage", "true", "[]"]:
  let expected = if text == "garbage": invalidSyntax elif text == "true": wrongType else: outOfRange
  assert rejected(fromJson(text, seq[int], flat)).kind == expected
  assert rejected(readJson(newStringStream(text), seq[int], flat)).kind == expected
let zero = DecodeLimits(maxItems: 0, maxStringBytes: 0, maxTotalItems: 0)
assert must(fromJson("[]", seq[int], zero)).len == 0
assert must(fromJson("\"\"", string, zero)).len == 0
let deep = """{"x":"","y":""" & repeat("[", 128) & repeat("]", 128) & "}"
limited(fromJson(deep, Row, DecodeLimits(maxDepth: 999)), "/y")

let one = DecodeLimits(maxStringBytes: 1)
let escaped = "\"\\u0061\""
let marker = "\"" & "\\nD^OOM\\u0000" & "\""
assert must(fromJson(marker, string)) == "\nD^OOM\0"
assert must(readJson(newStringStream(marker), string)) == "\nD^OOM\0"
let mixed = "\"a\\uD83C\\uDF0D\""
assert must(fromJson(escaped, string, one)) == "a"
assert must(readJson(newStringStream(escaped), string, one)) == "a"
assert must(fromJson(mixed, string, DecodeLimits(maxStringBytes: 5))) == "a🌍"
limited(fromJsonView(mixed, TextView, limits = DecodeLimits(maxStringBytes: 4)))
limited(fromJsonBorrowed("\"ab\"", TextSpan, one))
limited(borrowJsonString("\"ab\"", one))
limited(fromJson("""{"x":"","y":{"ab":1}}""", Row, one), "/y")
limited(fromJson("""{"x":"","y":"a\n"}""", Row, one), "/y")
limited(readJson(newStringStream("""{"x":"","y":"\u03bb"}"""), Row, one), "/y")
limited(readJson(newStringStream("\"" & repeat("a", 9000)), string, one))

# An exact byte cap permits EOF. Only one more byte may be read to detect excess.
let padded = "1" & repeat(" ", 4095)
let bytes = DecodeLimits(maxInputBytes: padded.len)
assert must(readJson(newStringStream(padded), int, bytes)) == 1
let extra = newStringStream(padded & "   ")
limited(readJson(extra, int, bytes))
try: assert extra.getPosition() == padded.len + 1
except: panic "stream position unavailable"
proc add(total: var int; n: sink int) {.raises: SerdeFailure.} = total += n
var total = 0
limited(readJsonArray(newStringStream("[1,2]"), int, total, add, DecodeLimits(maxItems: 1)))
assert total == 1

# A failure after a successful managed child must release it exactly once.
type
  Resource = object
    id: int
  Lease = ref Resource
var released = 0
func `=wasMoved`(x: var Resource) {.nodestroy, inline.} = zeroMem(addr x, sizeof(x))
proc `=destroy`(x: Resource) {.sideEffect.} = released += x.id
proc deserialize*[D: Deserializer](d: var D; t: typedesc[Lease]): Lease {.untyped, raises: SerdeFailure.} =
  result = Lease(id: d.readString().len)
limited(fromJson("""["a","ab"]""", seq[Lease], one), "/1")
when defined(gcOrc) or defined(gcYrc): GC_fullCollect()
assert released == 1
{.feature: "assumeSync".}
