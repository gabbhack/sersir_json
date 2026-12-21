import std/[assertions, result, tables]
import sersir/[derive, maps]
import sersir_json

assert toJson(high(uint64)).get("") == "18446744073709551615"
assert fromJson("18446744073709551615", uint64).get(0'u64) == high(uint64)
assert fromJson("18446744073709551616", uint64).error(default(SerdeError)).kind == outOfRange
assert fromJson("-1", uint8).error(default(SerdeError)).kind == outOfRange
assert fromJson("256", uint8).error(default(SerdeError)).kind == outOfRange
assert fromJson("1e-2", float32).get(0'f32) == 0.01'f32
assert fromJson("1.25", float64).get(0.0) == 1.25
assert fromJson("1e99", float32).error(default(SerdeError)).kind == outOfRange
assert fromJson("1e309", float64).error(default(SerdeError)).kind == outOfRange
assert toJson(Inf).error(default(SerdeError)).kind == invalidValue
assert toJson(NaN).error(default(SerdeError)).kind == invalidValue
assert toJson(1.25'f32).get("") == "1.25"
assert fromJson("[1,2,3]", array[2, int]).error(default(SerdeError)).path == "/2"
type Pair = tuple[id: uint32, weight: float32]
let wire = "[42,1.25]"
let pair = fromJson(wire, Pair).get(default(Pair))
assert pair.id == 42 and pair.weight == 1.25'f32
assert toJson(pair).get("") == wire
let m = fromJson("""{"a/b":[42,1.25]}""", Table[string, Pair]).get(initTable[string, Pair]())
assert toJson(m).get("") == """{"a/b":[42,1.25]}"""
assert fromJson("""{"a/b":1,"a/b":2}""", Table[string, int]).error(default(SerdeError)).path == "/a~1b"

serde:
  type Keys = object
    id {.aliases("this-is-a-long-alias-not-an-inline-string", "я", "x/~").}: uint32
    v {.renamed("a").}: float32
let text = """{"a":1.25,"this-is-a-long-alias-not-an-inline-string":9}"""
assert fromJson(text, Keys).get(default(Keys)).id == 9
assert fromJsonView(text, Keys).get(default(Keys)).id == 9
assert fromJsonBorrowed(text, Keys).isOk
assert fromJson("""{"я":4,"a":3}""", Keys).get(default(Keys)).id == 4
assert fromJson("""{"id":1,"\u0078/~":2}""", Keys).error(default(SerdeError)).path == "/x~1~0"
assert fromJson("""{"id":1,"\u0069d":2}""", Keys).error(default(SerdeError)).kind == duplicateField
assert fromJson("//comment\n2", int).isErr
assert fromJson("[true,]", seq[bool]).isErr
