import checkcalls
import sersir_json
import std/[assertions, opt]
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
assert must(toJson(child)) == childText
let parsed = must(fromJson("""{"base_id":7,"names":["A"],"v":"x"}""", Child[string]))
assert must(toJson(parsed)) == childText
let b = Box[int, seq[Opt[string]]](left: 42, right: @[none[string](), some("abc")])
let boxed = """{"left":42,"right":[null,"abc"]}"""
assert must(toJson(b)) == boxed
discard must(fromJson(boxed, typeof(b)))

let msg = Message[string, bool].Received(id: 1, msg: "ok", time: 3)
let text = """{"Received":{"id":1,"msg":"ok","time":3}}"""
assert must(toJson(msg)) == text
let back = must(fromJson(text, Message[string, bool]))
assert must(toJson(back)) == text
let tree = """{"Branch":{"first":{"Leaf":{"item":1}},"second":{"Leaf":{"item":2}}}}"""
try:
  let t = fromJson(tree, Tree[int])
  assert must(toJson(t)) == tree
except SerdeFailure as failure: panic diagnostic(failure).message
let active = must(fromJson("""{"payload":42,"state":"busy"}""", Job[int]))
assert must(toJson(active)) == """{"state":"busy","payload":42}"""
assert must(fromJson("""{"data":"ok"}""", Event)).kind == busy
discard must(fromJson("{}", Event))

# Empty payloads, grouped labels, external generic lookup and constructor names.
type Request = Envelope[string]
for wire in ["""{"action":{"no_op":{}}}""", """{"action":{"named_two":{"value":"x"}}}"""]:
  let r = must(fromJson(wire, Request))
  assert must(toJson(r)) == wire
let fallback = must(fromJson("{}", Narrow[1, int8]))
assert fallback.x == 3
let both = """{"a":false,"y":"test","b":false,"z":2}"""
let m = must(fromJson(both, Many))
assert must(toJson(m)) == both
let nested = """{"outer":true,"inner":true,"lo":9}"""
let n = must(fromJson(nested, Nested))
assert must(toJson(n)) == nested
discard must(fromJson("""{"base":1,"more":true}""", Identified))
let rs = """{"name":"p","x":3}"""
try:
  let r = fromJson(rs, Editor[int])
  assert must(toJson(r)) == rs
except SerdeFailure as failure: panic diagnostic(failure).message
let inactive = rejected(fromJson("""{"payload":1,"state":"idle"}""", Job[int]))
assert inactive.kind == invalidValue and inactive.path == "/payload"
let unknown = rejected(fromJson("""{"state":"other"}""", Job[int]))
assert unknown.kind == invalidValue and unknown.path == "/state"
assert rejected(fromJson("""{"data":"ok","length":1}""", Event)).kind == invalidValue
assert rejected(fromJson("""{"state":"done"}""", Job[int])).kind == missingField
assert rejected(fromJson("""{"payload":4}""", Job[int])).path == "/state"
let badTree = rejected(fromJson("""{"Branch":{"second":{"Leaf":{"item":1}}}}""", Tree[int]))
assert badTree.kind == missingField and badTree.path == "/Branch/first"
let badTag = rejected(fromJson("""{"No/Such":{}}""", Message[string, bool]))
assert badTag.kind == invalidValue and badTag.path == "/No~1Such"
assert rejected(fromJson("{}", Message[string, bool])).kind == missingField
let stop = """{"Stop":{"id":4,"time":1}}"""
assert must(toJson(must(fromJson(stop, Message[string, bool])))) == stop
let twice = rejected(fromJson("""{"Stop":{"id":0,"time":0},"Stop":{}}""", Message[string, bool]))
assert twice.kind == duplicateField and twice.path == "/Stop"
let mixed = rejected(fromJson("""{"Stop":{"id":0,"time":0},"Failure":{}}""", Message[string, bool]))
assert mixed.kind == invalidValue and mixed.path == "/Failure"
let shared = """{"Received":{"time":2,"msg":"data","id":1}}"""
try:
  let message = fromJsonView(shared, Message[TextView, int], copyEscapes = false)
  case message
  of Received(data): assert data.sharesInput and data.chars[0] == 'd'
  else: assert false
except SerdeFailure as failure: panic diagnostic(failure).message
