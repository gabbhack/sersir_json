## Independent wire literals, including escaped input keys and aliases.
import checkcalls, std/[assertions, opt]
import sersir, sersir_json

type
  Box[T] {.serde(transparent).} = object
    inner: T
  Header = ref object of RootObj
    id {.aliases("old/~").}: Box[int]
  Data[T] {.flattenable.} = object of Header
    text: Box[T]
    extra {.defaultValue: 4.}: int
  Record[T] {.serde(denyUnknownFields).} = object
    data {.flatten.}: Data[T]
    tag {.defaultValue.}: Opt[int]
  Required {.serde.} = object
    item: Box[Opt[int]]

let src = """{"id":7,"text":"abcdefg","extra":4,"tag":null}"""
let reordered = """{"\u0074ext":"abcdefg","old/~":7}"""
let value = must(fromJson(reordered, Box[Record[string]]))
assert value.inner.data.id.inner == 7 and value.inner.data.extra == 4
assert value.inner.tag.isNone and must(toJson(value)) == src
assert must(fromJson("null", Box[Opt[int]])).inner.isNone
assert rejected(fromJson("{}", Required)).kind == missingField
assert must(fromJson("""{"item":null}""", Required)).item.inner.isNone
try:
  let doc = fromJsonBorrowed(src, Box[Record[TextSpan]])
  let slice = doc[doc.value.inner.data.text.inner]
  assert cast[uint](addr slice[0]) == cast[uint](readRawData(src, 16))
  assert slice == "abcdefg" and must(toJson(doc)) == src
  assert rejected(toJson(doc.value)).path == "/text"
except SerdeFailure as failure: panic diagnostic(failure).message

template fails(input, error, pathName: untyped) {.untyped.} =
  block:
    let e = rejected(fromJson(input, Box[Record[string]]))
    assert e.kind == error and e.path == pathName
fails("""{"text":"abc","id":1,"old/~":2}""", duplicateField, "/old~1~0")
fails("""{"old/~":false}""", wrongType, "/old~1~0")
fails("""{"id":1}""", missingField, "/text")
fails("""{"data":{}}""", unknownField, "/data")
fails(src & "0", trailingData, "")
for i in 0 ..< src.len:
  let e = rejected(fromJsonView(src[0 ..< i], Box[Record[string]]))
  assert e.message.len != 0
let escaped = """{"id":1,"text":"a\nb"}"""
assert rejected(fromJsonBorrowed(escaped, Record[TextSpan])).path == "/text"

# An unrelated private overload must not turn a peek into proof of progress.
func consumesPresence[D](reader: D): bool = false
type
  Base = ref object of RootObj
  Chain {.serde(transparent).} = ref object of Base
    next: Opt[Chain]
  Parent {.serde.} = object
    link: Box[Chain]
  Indirect {.serde(transparent).} = ref object
    next: Box[Opt[Box[Indirect]]]
assert must(fromJson("null", Chain)).next.isNone
assert rejected(fromJson("1", Chain)).kind == unsupportedValue
assert must(fromJsonView("null", Chain)).next.isNone
assert rejected(fromJsonView("1", Chain)).kind == unsupportedValue
assert must(fromJsonBorrowed("null", Chain)).value.next.isNone
assert rejected(fromJsonBorrowed("1", Chain)).kind == unsupportedValue
let bad = rejected(fromJson("""{"link":1}""", Parent))
assert bad.kind == unsupportedValue and bad.path == "/link"
assert rejected(fromJson("1", Indirect)).kind == unsupportedValue
assert must(fromJson("null", Indirect)).next.inner.isNone

# An open override for the option itself can consume a non-null token.
type Custom {.serde(transparent).} = ref object
  next: Opt[Custom]
proc deserialize*[D: Deserializer](d: var D; t: typedesc[Opt[Custom]]): Opt[Custom] {.raises: SerdeFailure.} =
  discard deserialize(d, int)
  result = none[Custom]()
assert must(fromJson("1", Custom)).next.isNone
