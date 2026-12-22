import checkcalls
import std/[assertions, tables]
import sersir, sersir/maps
import sersir_json

assert must(toJson(high(uint64))) == "18446744073709551615"
assert must(fromJson("18446744073709551615", uint64)) == high(uint64)
assert rejected(fromJson("18446744073709551616", uint64)).kind == outOfRange
assert rejected(fromJson("-1", uint8)).kind == outOfRange
assert rejected(fromJson("256", uint8)).kind == outOfRange
assert must(fromJson("1e-2", float32)) == 0.01'f32
assert must(fromJson("1.25", float64)) == 1.25
assert rejected(fromJson("1e99", float32)).kind == outOfRange
assert rejected(fromJson("1e309", float64)).kind == outOfRange
assert rejected(toJson(Inf)).kind == invalidValue
assert rejected(toJson(NaN)).kind == invalidValue
assert must(toJson(1.25'f32)) == "1.25"
assert rejected(fromJson("[1,2,3]", array[2, int])).path == "/2"
type Pair = tuple[id: uint32, weight: float32]
let wire = "[42,1.25]"
let pair = must(fromJson(wire, Pair))
assert pair.id == 42 and pair.weight == 1.25'f32
assert must(toJson(pair)) == wire
let m = must(fromJson("""{"a/b":[42,1.25]}""", Table[string, Pair]))
assert must(toJson(m)) == """{"a/b":[42,1.25]}"""
assert rejected(fromJson("""{"a/b":1,"a/b":2}""", Table[string, int])).path == "/a~1b"

type Keys {.serde.} = object
  id {.aliases("this-is-a-long-alias-not-an-inline-string", "я", "x/~").}: uint32
  v {.renamed("a").}: float32
let text = """{"a":1.25,"this-is-a-long-alias-not-an-inline-string":9}"""
assert must(fromJson(text, Keys)).id == 9
assert must(fromJsonView(text, Keys)).id == 9
discard must(fromJsonBorrowed(text, Keys))
assert must(fromJson("""{"я":4,"a":3}""", Keys)).id == 4
assert rejected(fromJson("""{"id":1,"\u0078/~":2}""", Keys)).path == "/x~1~0"
assert rejected(fromJson("""{"id":1,"\u0069d":2}""", Keys)).kind == duplicateField
discard rejected(fromJson("//comment\n2", int))
discard rejected(fromJson("[true,]", seq[bool]))
