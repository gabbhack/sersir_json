import sersir_json
import std/[assertions, result, opt]
import sersir
# Import only the types, not their overloads. Their codecs must still be found.
from models import User, UserId

proc expectError[T](r: Result[T, SerdeError]; kind: ErrorKind; path = "") =
  assert r.isErr, "expected " & $kind & " at " & path
  let e = r.error(default(SerdeError))
  assert e.kind == kind, "expected " & $kind & ", got " & $e.kind & ": " & e.message
  assert e.path == path, "expected " & path & ", got " & e.path
  assert e.message.len > 0

let ada = User(id: UserId(7), name: "Ada", active: true, scores: @[2'i8, 3'i8], alias: none[string]())
let json = """{"id":7,"name":"Ada","active":true,"scores":[2,3],"alias":null}"""
proc checkAda(r: Result[User, SerdeError]) =
  assert r.isOk, r.error(default(SerdeError)).message
  let u = r.get(default(User))
  assert int(u.id) == 7 and u.name == "Ada" and u.active
  assert u.scores == ada.scores and u.alias.isNone

# Compare each direction to a fixed example, not only to its own inverse.
let text = toJson(ada)
assert text.get("") == json
checkAda(fromJson(json, User))
checkAda(fromJson(""" { "scores":[2, 3], "active":true,"name":"Ada","id":7 } """, User))
let group = fromJson("[" & json & "]", seq[User])
assert group.isOk
assert toJson(group.get(@[])).get("") == "[" & json & "]"
let nick = some("Мир\n\"\\")
let quoted = toJson(nick)
assert quoted.get("") == "\"Мир\\n\\\"\\\\\""
let restored = fromJson(quoted.get(""), Opt[string])
assert restored.get(none[string]()).get("") == nick.get("")
expectError(toJson(some(none[int]())), unsupportedValue)
let empty = fromJson("[]", seq[bool])
assert empty.isOk and empty.get(@[true]).len == 0
assert fromJson("-9223372036854775808", int64).get(0'i64) == low(int64)
assert fromJson("127", int8).get(0'i8) == 127'i8
expectError(fromJson("9223372036854775808", int64), outOfRange)
expectError(fromJson("-129", int8), outOfRange)
expectError(fromJson("01", int), invalidSyntax)
expectError(fromJson("null", int), wrongType)
expectError(fromJson("true false", bool), trailingData)
expectError(fromJson("true\0false", bool), invalidSyntax)
expectError(fromJson("[1 2]", seq[int]), invalidSyntax)
expectError(fromJson("{}", User), missingField, "/id")
expectError(fromJson("""{"id":0}""", User), invalidValue, "/id")
expectError(fromJson("""{"id":1,"id":2}""", User), duplicateField, "/id")
expectError(fromJson("""{"alias":null,"alias":"x"}""", User), duplicateField, "/alias")
expectError(fromJson("""{"a/b~c":1}""", User), unknownField, "/a~1b~0c")
expectError(fromJson("""[{"scores":[1,128]}]""", seq[User]), outOfRange, "/0/scores/1")
expectError(fromJson("""{"active":1}""", User), wrongType, "/active")
expectError(toJson(default(User)), invalidValue, "/id")

type Internal = object
  secret: int
assert not compiles(toJson(Internal(secret: 1)))

type
  Open = object
    id {.aliases("old").}: int
    flag {.defaultValue: true.}: bool
    note: Opt[string]
  Strict {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    userId: int
    ignored {.skipDeserializing, aliases("old").}: bool
deriveSerde(Open)
let row = fromJson("""{"extra":[{},false],"old":7}""", Open).get(default(Open))
assert row.id == 7 and row.flag and row.note.isNone
expectError(fromJson("""{"id":1,"old":2}""", Open), duplicateField, "/old")
expectError(fromJson("""{"id":1,"flag":42}""", Open), wrongType, "/flag")
expectError(fromJson("""{"extra":1}""", Strict), unknownField, "/extra")
assert fromJson("""{"user_id":7,"ignored":[1,2]}""", Strict).get(default(Strict)).userId == 7

expectError(fromJson("""{"ignored":{},"old":2}""", Strict), duplicateField, "/old")
expectError(fromJson("""{"old":1,"ignored":2}""", Strict), duplicateField, "/ignored")
expectError(fromJson("""{"old":1,"\u006fld":2}""", Strict), duplicateField, "/old")

from hookmodels import Counter, Item
proc writeId[S: Serializer](v: int; s: var S) = assert false
proc readId[D: Deserializer](d: var D): int = 0
let encoded = toJson(Counter(id: 1)).get("")
assert encoded == """{"id":2}"""
assert fromJson(encoded, Counter).get(default(Counter)).id == 1

func omit(token: string): bool = false
assert toJson(Item(token: "demo")).get("error") == "{}"
