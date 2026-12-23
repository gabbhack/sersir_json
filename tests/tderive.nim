import checkcalls
import sersir_json
import std/[assertions, opt]
import sersir

var unknownKeys {.threadvar.}: seq[string]
var calls {.threadvar.}: int
proc report(model, key: string) = unknownKeys.add model & "." & key
proc isZero(i: int): bool =
  inc calls
  result = i == 0
func defaultFor[T: HasDefault](): T =
  when T is int: result = 42
  else: result = default(T)

proc writeShift[S: Serializer](v: int; s: var S) {.raises: SerdeFailure.} = serialize(s, v + 1)
proc readShift[D: Deserializer](d: var D): int {.raises: SerdeFailure.} = deserialize(d, int) - 1

type Offset = object
proc serialize*[S: Serializer](codec: typedesc[Offset]; v: int; s: var S) {.raises: SerdeFailure.} = writeShift(v, s)
proc deserialize*[D: Deserializer](codec: typedesc[Offset]; d: var D): int {.raises: SerdeFailure.} = readShift(d)

type
  Profile* {.serde(renameAll(SnakeCase), skipPrivate, onUnknownKeys(report)).} = object
    firstName* {.aliases("name", SnakeCase).}: string
    id* {.renamed("user-id").}: int
    quota* {.defaultValue: 3, skipSerializeIf(isZero).}: int
    memo* {.skipped.}: string
    secret: string
  Flags {.serde(defaultValue(defaultFor)).} = object
    writeOnly {.skipDeserializing.}: int
    readOnly {.skipSerializing.}: int
    oldName {.renameSerialize("new"), renameDeserialize("old").}: int
    note {.defaultValue.}: int
  Event {.serde.} = object
    stamp {.deserWith(Offset).}: int
    delta {.serializeWith(writeShift), deserializeWith(readShift).}: int
    `type`: string
  Answer {.serde.} = object
    case success {.untagged.}: bool
    of true: value: int
    of false: error: string
let u = Profile(firstName: "Ada", id: 2, memo: "hidden", secret: "private")
let text = must(toJson(u))
assert text == """{"first_name":"Ada","user-id":2}""", "skip"
assert calls == 1
let back = must(fromJson("""{"name":"Ada","nested":[null,{"data":[1,2.0]}],"user-id":2,"memo":true}""", Profile))
let profile = back
assert profile.firstName == "Ada" and profile.id == 2 and profile.quota == 3
assert profile.secret == "" and profile.memo == ""
assert unknownKeys == @["Profile.nested"]
assert must(toJson(profile)) == """{"first_name":"Ada","user-id":2,"quota":3}"""
assert calls == 2
let repeated = rejected(fromJson("""{"name":"a","first_name":"b"}""", Profile))
assert repeated.kind == duplicateField and repeated.path == "/first_name"
let flags = must(fromJson("""{"old":4,"readOnly":7,"writeOnly":[false]}""", Flags))
assert must(toJson(flags)) == """{"writeOnly":42,"new":4,"note":0}"""
let e = Event(stamp: 1, delta: 3, `type`: "ok")
let eventText = """{"stamp":2,"delta":4,"type":"ok"}"""
assert must(toJson(e)) == eventText
assert must(fromJson(eventText, Event)) == e
let okText = """{"value":5}"""
assert must(toJson(Answer(success: true, value: 5))) == okText
let answer = must(fromJson(okText, Answer))
assert answer.success and answer.value == 5
let other = must(fromJson("""{"error":"no"}""", Answer))
assert not other.success and other.error == "no"
assert rejected(fromJson("""{"value":5,"error":"no"}""", Answer)).kind == invalidValue

# Only the nominal type crosses the module boundary.
from nested import One
let nestedJson = """{"two":{"three":{"four":{"five":{"six":{"seven":{}}}}}}}"""
let deep = must(fromJson(nestedJson, One))
assert must(toJson(deep)) == nestedJson

proc writeNote[S: Serializer](v: Opt[string]; s: var S) {.raises: SerdeFailure.} = serialize(s, v)
proc readNote[D: Deserializer](d: var D): Opt[string] {.raises: SerdeFailure.} = deserialize(d, Opt[string])

type
  Redacted {.serde(skipPrivateSerializing).} = object
    title*: string
    private: int
  PublicInput {.serde(skipPrivateDeserializing).} = object
    title*: string
    private: int
  Notes {.serde.} = object
    note {.serializeWith(writeNote), deserializeWith(readNote).}: Opt[string]
    more: seq[Opt[string]]
  Flag {.serde.} = object
    case hasValue {.untagged.}: bool
    of true: payload: int
    else: discard
  Names {.serde.} = object
    testCamel {.renamed(CamelCase).}: int
    firstName {.renamed(CobolCase).}: int
    testKebab {.renamed(KebabCase).}: int
    testPascal {.renamed(PascalCase).}: int
    testPath {.renamed(PathCase).}: int
    testPlain {.renamed(PlainCase).}: int
    testSnake {.renamed(SnakeCase).}: int
    testTrain {.renamed(TrainCase).}: int
    testUpper {.renamed(UpperSnakeCase).}: int
    literal {.renamed("a\"b/c").}: int
let priv = """{"title":"A","private":7}"""
let redacted = must(fromJson(priv, Redacted))
assert redacted.private == 7
assert must(toJson(redacted)) == """{"title":"A"}"""
let public = must(fromJson(priv, PublicInput))
assert public.title == "A" and public.private == 0
assert must(toJson(public)) == """{"title":"A","private":0}"""
let notes = """{"note":"memo","more":["text",null]}"""
assert must(toJson(must(fromJson(notes, Notes)))) == notes
let flag = must(fromJson("{}", Flag))
assert not flag.hasValue
let names = """{"testCamel":0,"FIRST-NAME":0,"test-kebab":0,"TestPascal":0,"test/path":0,"test plain":0,"test_snake":0,"Test-Train":0,"TEST_UPPER":0,"a\"b/c":0}"""
assert must(toJson(default(Names))) == names
discard must(fromJson(names, Names))

proc strict(model: static[string]; field: string) {.raises: SerdeFailure.} =
  reject(unknownField, model & ": unknown field " & field)
proc readGeneric[T; D: Deserializer](d: var D): T {.untyped, raises: SerdeFailure.} = deserialize(d, T)
type Entry {.serde(onUnknownKeys(strict)).} = object
  number {.deserializeWith(readGeneric).}: int
let forward = must(fromJson("""{"future":[1,{"k":null}],"title":"kept"}""", PublicInput))
assert forward.title == "kept"
let unexpected = rejected(fromJson("""{"new/key":true}""", Entry))
assert unexpected.kind == unknownField and unexpected.path == "/new~1key"
assert must(fromJson("""{"number":4}""", Entry)).number == 4
