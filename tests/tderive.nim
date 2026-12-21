import sersir_json
import std/[assertions, result, opt]
import sersir/derive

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

serde:
  type
    Profile* {.renameAll(SnakeCase), skipPrivate, onUnknownKeys(report).} = object
      firstName* {.aliases("name", SnakeCase).}: string
      id* {.renamed("user-id").}: int
      quota* {.defaultValue: 3, skipSerializeIf(isZero).}: int
      memo* {.skipped.}: string
      secret: string
    Flags {.defaultValue(defaultFor).} = object
      writeOnly {.skipDeserializing.}: int
      readOnly {.skipSerializing.}: int
      oldName {.renameSerialize("new"), renameDeserialize("old").}: int
      note {.defaultValue.}: int
    Event = object
      stamp {.deserWith(Offset).}: int
      delta {.serializeWith(writeShift), deserializeWith(readShift).}: int
      `type`: string
    Answer = object
      case success {.untagged.}: bool
      of true: value: int
      of false: error: string

let u = Profile(firstName: "Ada", id: 2, memo: "hidden", secret: "private")
let text = toJson(u)
assert text.get("") == """{"first_name":"Ada","user-id":2}""", "skip"
assert calls == 1
let back = fromJson("""{"name":"Ada","nested":[null,{"data":[1,2.0]}],"user-id":2,"memo":true}""", Profile)
assert back.isOk, back.error(default(SerdeError)).message
let profile = back.get(default(Profile))
assert profile.firstName == "Ada" and profile.id == 2 and profile.quota == 3
assert profile.secret == "" and profile.memo == ""
assert unknownKeys == @["Profile.nested"]
assert toJson(profile).get("") == """{"first_name":"Ada","user-id":2,"quota":3}"""
assert calls == 2
let repeated = fromJson("""{"name":"a","first_name":"b"}""", Profile).error(default(SerdeError))
assert repeated.kind == duplicateField and repeated.path == "/first_name"
let flags = fromJson("""{"old":4,"readOnly":7,"writeOnly":[false]}""", Flags)
assert flags.isOk
assert toJson(flags.get(default(Flags))).get("") == """{"writeOnly":42,"new":4,"note":0}"""
let e = Event(stamp: 1, delta: 3, `type`: "ok")
let eventText = """{"stamp":2,"delta":4,"type":"ok"}"""
assert toJson(e).get("") == eventText
assert fromJson(eventText, Event).get(default(Event)) == e
let okText = """{"value":5}"""
assert toJson(Answer(success: true, value: 5)).get("") == okText
let answer = fromJson(okText, Answer).get(default(Answer))
assert answer.success and answer.value == 5
let other = fromJson("""{"error":"no"}""", Answer).get(default(Answer))
assert not other.success and other.error == "no"
assert fromJson("""{"value":5,"error":"no"}""", Answer).error(default(SerdeError)).kind == invalidValue

# Only the nominal type crosses the module boundary.
from nested import One
let nestedJson = """{"two":{"three":{"four":{"five":{"six":{"seven":{}}}}}}}"""
let deep = fromJson(nestedJson, One)
assert deep.isOk
assert toJson(deep.get(default(One))).get("") == nestedJson

proc writeNote[S: Serializer](v: Opt[string]; s: var S) {.raises: SerdeFailure.} = serialize(s, v)
proc readNote[D: Deserializer](d: var D): Opt[string] {.raises: SerdeFailure.} = deserialize(d, Opt[string])

serde:
  type
    Redacted {.skipPrivateSerializing.} = object
      title*: string
      private: int
    PublicInput {.skipPrivateDeserializing.} = object
      title*: string
      private: int
    Notes = object
      note {.serializeWith(writeNote), deserializeWith(readNote).}: Opt[string]
      more: seq[Opt[string]]
    Flag = object
      case hasValue {.untagged.}: bool
      of true: payload: int
      else: discard
    Names = object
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
let redacted = fromJson(priv, Redacted).get(default(Redacted))
assert redacted.private == 7
assert toJson(redacted).get("") == """{"title":"A"}"""
let public = fromJson(priv, PublicInput).get(default(PublicInput))
assert public.title == "A" and public.private == 0
assert toJson(public).get("") == """{"title":"A","private":0}"""
let notes = """{"note":"memo","more":["text",null]}"""
assert toJson(fromJson(notes, Notes).get(default(Notes))).get("") == notes
let flag = fromJson("{}", Flag)
assert flag.isOk and not flag.get(default(Flag)).hasValue
let names = """{"testCamel":0,"FIRST-NAME":0,"test-kebab":0,"TestPascal":0,"test/path":0,"test plain":0,"test_snake":0,"Test-Train":0,"TEST_UPPER":0,"a\"b/c":0}"""
assert toJson(default(Names)).get("") == names
assert fromJson(names, Names).isOk

proc strict(model: static[string]; field: string) {.raises: SerdeFailure.} =
  reject(unknownField, model & ": unknown field " & field)
proc readGeneric[T; D: Deserializer](d: var D): T {.untyped, raises: SerdeFailure.} = deserialize(d, T)
serde:
  type Entry {.onUnknownKeys(strict).} = object
    number {.deserializeWith(readGeneric).}: int
let forward = fromJson("""{"future":[1,{"k":null}],"title":"kept"}""", PublicInput)
assert forward.get(default(PublicInput)).title == "kept"
let unexpected = fromJson("""{"new/key":true}""", Entry).error(default(SerdeError))
assert unexpected.kind == unknownField and unexpected.path == "/new~1key"
assert fromJson("""{"number":4}""", Entry).get(default(Entry)).number == 4
