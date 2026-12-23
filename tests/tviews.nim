import checkcalls
import sersir_json
import sersir
import std/[assertions, opt]

type Entry[T] {.serde.} = object
  name: T
  id: int
  tags: seq[Opt[T]]
proc check() =
  var input = """{"name":"a long unescaped string", "id":-23,"tags":[null,"", "a\tb"]}"""
  input.add ' '
  let expected = cast[uint](readRawData(input, 9))
  try:
    let row = fromJsonView(move(input), Entry[TextView])
    assert row.id == -23
    assert row.name.sharesInput
    let slice = row.name.chars
    assert cast[uint](addr slice[0]) == expected
    assert $row.name == "a long unescaped string"
    assert row.tags.len == 3 and row.tags[0].isNone
    assert row.tags[1].get(default(TextView)).sharesInput
    let escaped = row.tags[2].get(default(TextView))
    assert not escaped.sharesInput and $escaped == "a\tb"
    assert must(toJson(row)) == """{"name":"a long unescaped string","id":-23,"tags":[null,"","a\tb"]}"""
  except SerdeFailure as failure: panic diagnostic(failure).message
check()

# A view outlives the reader. A caller retaining the input can change its own
# string without modifying the source now held by the view.
proc retain(): TextView =
  var text = "\"stable long UTF-8: Юникод\""
  let parsed = must(fromJsonView(text, TextView))
  text[1] = 'X'
  assert text[1] == 'X'
  result = parsed
let retained = retain()
assert retained.sharesInput and $retained == "stable long UTF-8: Юникод"
assert must(toJson(retained)) == "\"stable long UTF-8: Юникод\""
let inline = must(fromJsonView("\"ok\"", TextView))
assert inline.sharesInput and inline.chars[1] == 'k'
assert default(TextView).chars.len == 0
let copied = must(fromJson("\"owned\"", TextView))
assert not copied.sharesInput and $copied == "owned"
let escaped = must(fromJsonView("\"\\uD83C\\uDF0D \\u03bb\\n\\\\\\\"\"", TextView))
assert not escaped.sharesInput and $escaped == "🌍 λ\n\\\""
let denied = rejected(fromJsonView("""{"name":"x","id":1,"tags":[null,"m\tn"]}""",
                          Entry[TextView], copyEscapes = false))
assert denied.kind == unsupportedValue and denied.path == "/tags/1"
let unknown = """{"\u006eame":"ok","extra":{"v":[false,42.5e-2,null]},"id":9,"tags":[]}"""
let row = must(fromJsonView(unknown, Entry[TextView], copyEscapes = false))
assert row.name.sharesInput
assert must(fromJsonView("[\"x\",\"x\"]", seq[string])) == @["x", "x"]
assert must(fromJsonView(" -9223372036854775808 ", int64)) == low(int64)
assert rejected(fromJsonView("9223372036854775808", int64)).kind == outOfRange
assert rejected(fromJsonView("01", int)).kind == invalidSyntax
assert rejected(fromJsonView("2.5", int)).kind == wrongType
assert rejected(fromJsonView("null 42", Opt[TextView])).kind == trailingData
discard rejected(fromJsonView("\"ok\"\0", TextView))
assert rejected(fromJsonView("\"\xFF\"", TextView)).kind == invalidValue
for bad in ["\"", "\"x\\", "\"\\b", "\"\\z\"", "\"\\u12\"", "\"\\uABCF\\uD800\"", "\"\\udc00\"",
            "\"\\uD800\\u0000\"", "\"a\n\"", "\"a\0\""]:
  assert rejected(fromJsonView(bad, TextView)).kind == invalidSyntax
