import sersir_json
import std/[assertions, result, opt]
import sersir
from sumtypes import Envelope

type
  Box[D, S] {.serde.} = object
    left: D
    right: S
  Base[A: SomeSignedInt; B] {.serde(renameAll(SnakeCase), skipPrivate).} = object of RootObj
    baseId*: A
    names*: seq[B]
    secret: string
  Middle[T] {.serde.} = object of Base[int, T]
    active {.defaultValue: true.}: bool
  Child[T] {.serde.} = object of Middle[T]
    value {.aliases("v").}: T
  Message[T, E] {.serde.} = object
    id: int
    case
    of Stop: discard
    of Received: msg: T
    of Failure:
      code: int
      reason: E
    time: int
  Tree[T] {.serde.} = ref object
    case
    of Leaf: item: T
    of Branch: first, second: Tree[T]
  Kind = enum idle, busy, done
  Job[T] {.serde.} = object
    case kind {.renamed("state").}: Kind
    of idle: discard
    of busy, done: payload: T
  Event {.serde.} = object
    case kind {.untagged.}: Kind
    of busy: data: string
    of done: length: int
    else: discard
  Narrow[N: static[int]; T] {.serde.} = object
    x {.defaultValue: 3.}: T
  Visible {.serde, inheritable.} = object
    base: int
  Identified {.serde.} = object of Visible
    more: bool
  User {.serde.} = ref object of RootObj
    name: string
  Editor[T] {.serde.} = ref object of User
    x: T
  Many {.serde.} = object
    case a: bool
    of true: x: int
    else: y: string
    case b: bool
    of false: z: int
    else: discard
  Nested {.serde.} = object
    case outer: bool
    of true:
      case inner: bool
      of true: lo: int
      else: hi: string
    else: plain: int
let child = Child[string](baseId: 7, names: @["A"], value: "x", active: true, secret: "hidden")
let childText = """{"base_id":7,"names":["A"],"active":true,"value":"x"}"""
assert toJson(child).get("") == childText
let parsed = fromJson("""{"base_id":7,"names":["A"],"v":"x"}""", Child[string])
assert parsed.isOk
assert toJson(parsed.get(default(Child[string]))).get("") == childText
let b = Box[int, seq[Opt[string]]](left: 42, right: @[none[string](), some("abc")])
let boxed = """{"left":42,"right":[null,"abc"]}"""
assert toJson(b).get("") == boxed
assert fromJson(boxed, typeof(b)).isOk

let msg = Message[string, bool].Received(id: 1, msg: "ok", time: 3)
let text = """{"Received":{"id":1,"msg":"ok","time":3}}"""
assert toJson(msg).get("") == text
let back = fromJson(text, Message[string, bool])
assert back.isOk
assert toJson(back.get(default(Message[string, bool]))).get("") == text
let tree = """{"Branch":{"first":{"Leaf":{"item":1}},"second":{"Leaf":{"item":2}}}}"""
case fromJson(tree, Tree[int])
of Ok(t): assert toJson(t).get("") == tree
of Err(e): assert false, e.message
let active = fromJson("""{"payload":42,"state":"busy"}""", Job[int])
assert active.isOk
assert toJson(active.get(default(Job[int]))).get("") == """{"state":"busy","payload":42}"""
assert fromJson("""{"data":"ok"}""", Event).get(default(Event)).kind == busy
assert fromJson("{}", Event).isOk

# Empty payloads, grouped labels, external generic lookup and constructor names.
type Request = Envelope[string]
for wire in ["""{"action":{"no_op":{}}}""", """{"action":{"named_two":{"value":"x"}}}"""]:
  let r = fromJson(wire, Request)
  assert r.isOk
  assert toJson(r.get(default(Request))).get("") == wire
let fallback = fromJson("{}", Narrow[1, int8])
assert fallback.isOk and fallback.get(default(Narrow[1, int8])).x == 3
let both = """{"a":false,"y":"test","b":false,"z":2}"""
let m = fromJson(both, Many)
assert m.isOk and toJson(m.get(default(Many))).get("") == both
let nested = """{"outer":true,"inner":true,"lo":9}"""
let n = fromJson(nested, Nested)
assert n.isOk and toJson(n.get(default(Nested))).get("") == nested
assert fromJson("""{"base":1,"more":true}""", Identified).isOk
let rs = """{"name":"p","x":3}"""
case fromJson(rs, Editor[int])
of Ok(r): assert toJson(r).get("") == rs
of Err(e): assert false, e.message
let inactive = fromJson("""{"payload":1,"state":"idle"}""", Job[int]).error(default(SerdeError))
assert inactive.kind == invalidValue and inactive.path == "/payload"
let unknown = fromJson("""{"state":"other"}""", Job[int]).error(default(SerdeError))
assert unknown.kind == invalidValue and unknown.path == "/state"
assert fromJson("""{"data":"ok","length":1}""", Event).error(default(SerdeError)).kind == invalidValue
assert fromJson("""{"state":"done"}""", Job[int]).error(default(SerdeError)).kind == missingField
assert fromJson("""{"payload":4}""", Job[int]).error(default(SerdeError)).path == "/state"
let badTree = fromJson("""{"Branch":{"second":{"Leaf":{"item":1}}}}""", Tree[int]).error(default(SerdeError))
assert badTree.kind == missingField and badTree.path == "/Branch/first"
let badTag = fromJson("""{"No/Such":{}}""", Message[string, bool]).error(default(SerdeError))
assert badTag.kind == invalidValue and badTag.path == "/No~1Such"
assert fromJson("{}", Message[string, bool]).error(default(SerdeError)).kind == missingField
let stop = """{"Stop":{"id":4,"time":1}}"""
assert toJson(fromJson(stop, Message[string, bool]).get(default(Message[string, bool]))).get("") == stop
let twice = fromJson("""{"Stop":{"id":0,"time":0},"Stop":{}}""", Message[string, bool]).error(default(SerdeError))
assert twice.kind == duplicateField and twice.path == "/Stop"
let mixed = fromJson("""{"Stop":{"id":0,"time":0},"Failure":{}}""", Message[string, bool]).error(default(SerdeError))
assert mixed.kind == invalidValue and mixed.path == "/Failure"
let shared = """{"Received":{"time":2,"msg":"data","id":1}}"""
case fromJsonView(shared, Message[TextView, int], copyEscapes = false)
of Ok(message):
  case message
  of Received(data): assert data.sharesInput and data.chars[0] == 'd'
  else: assert false
of Err(e): assert false, e.message
