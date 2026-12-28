import checkcalls
import sersir_json
import std/[assertions, opt]
import sersir
# Import only the types, not their overloads. Their codecs must still be found.
from models import User, UserId

proc expectError(e: SerdeError; kind: ErrorKind; path = "") =
  assert e.kind == kind, "expected " & $kind & ", got " & $e.kind & ": " & e.message
  assert e.path == path, "expected " & path & ", got " & e.path
  assert e.message.len > 0

let ada = User(id: UserId(7), name: "Ada", active: true, scores: @[2'i8, 3'i8], alias: none[string]())
let json = """{"id":7,"name":"Ada","active":true,"scores":[2,3],"alias":null}"""
proc checkAda(u: User) =
  assert int(u.id) == 7 and u.name == "Ada" and u.active
  assert u.scores == ada.scores and u.alias.isNone

# Compare each direction to a fixed example, not only to its own inverse.
let text = must(toJson(ada))
assert text == json
checkAda(must(fromJson(json, User)))
checkAda(must(fromJson(""" { "scores":[2, 3], "active":true,"name":"Ada","id":7 } """, User)))
let group = must(fromJson("[" & json & "]", seq[User]))
assert must(toJson(group)) == "[" & json & "]"
let nick = some("Мир\n\"\\")
let quoted = must(toJson(nick))
assert quoted == "\"Мир\\n\\\"\\\\\""
let restored = must(fromJson(quoted, Opt[string]))
assert restored.get("") == nick.get("")
expectError(rejected(toJson(some(none[int]()))), unsupportedValue)
let empty = must(fromJson("[]", seq[bool]))
assert empty.len == 0
assert must(fromJson("-9223372036854775808", int64)) == low(int64)
assert must(fromJson("127", int8)) == 127'i8
expectError(rejected(fromJson("9223372036854775808", int64)), outOfRange)
expectError(rejected(fromJson("-129", int8)), outOfRange)
expectError(rejected(fromJson("01", int)), invalidSyntax)
expectError(rejected(fromJson("null", int)), wrongType)
expectError(rejected(fromJson("true false", bool)), trailingData)
expectError(rejected(fromJson("true\0false", bool)), invalidSyntax)
expectError(rejected(fromJson("[1 2]", seq[int])), invalidSyntax)
expectError(rejected(fromJson("{}", User)), missingField, "/id")
expectError(rejected(fromJson("""{"id":0}""", User)), invalidValue, "/id")
expectError(rejected(fromJson("""{"id":1,"id":2}""", User)), duplicateField, "/id")
expectError(rejected(fromJson("""{"alias":null,"alias":"x"}""", User)), duplicateField, "/alias")
expectError(rejected(fromJson("""{"a/b~c":1}""", User)), unknownField, "/a~1b~0c")
expectError(rejected(fromJson("""[{"scores":[1,128]}]""", seq[User])), outOfRange, "/0/scores/1")
expectError(rejected(fromJson("""{"active":1}""", User)), wrongType, "/active")
expectError(rejected(toJson(default(User))), invalidValue, "/id")

type Internal = object
  secret: int
assert not compiles(toJson(Internal(secret: 1)))

type
  Open {.serde.} = object
    id {.aliases("old").}: int
    flag {.defaultValue: true.}: bool
    note {.defaultValue.}: Opt[string]
  Strict {.deserialize(denyUnknownFields, renameAll(SnakeCase)).} = object
    userId: int
    ignored {.skipDeserializing, aliases("old").}: bool
let row = must(fromJson("""{"extra":[{},false],"old":7}""", Open))
assert row.id == 7 and row.flag and row.note.isNone
expectError(rejected(fromJson("""{"id":1,"old":2}""", Open)), duplicateField, "/old")
expectError(rejected(fromJson("""{"id":1,"flag":42}""", Open)), wrongType, "/flag")
expectError(rejected(fromJson("""{"extra":1}""", Strict)), unknownField, "/extra")
assert must(fromJson("""{"user_id":7,"ignored":[1,2]}""", Strict)).userId == 7

expectError(rejected(fromJson("""{"ignored":{},"old":2}""", Strict)), duplicateField, "/old")
expectError(rejected(fromJson("""{"old":1,"ignored":2}""", Strict)), duplicateField, "/ignored")
expectError(rejected(fromJson("""{"old":1,"\u006fld":2}""", Strict)), duplicateField, "/old")

from hookmodels import Counter, Item
proc writeId[S: Serializer](v: int; s: var S) = assert false
proc readId[D: Deserializer](d: var D): int = 0
let encoded = must(toJson(Counter(id: 1)))
assert encoded == """{"id":2}"""
assert must(fromJson(encoded, Counter)).id == 1

func omit(token: string): bool = false
assert must(toJson(Item(token: "demo"))) == "{}"
