import sersir_json
import sersir/derive
import std/[assertions, result, opt]

serde:
  type Entry[T] = object
    name: T
    id: int
    tags: seq[Opt[T]]

proc check() =
  var input = """{"name":"a long unescaped string", "id":-23,"tags":[null,"", "a\tb"]}"""
  input.add ' '
  let expected = cast[uint](readRawData(input, 9))
  case fromJsonView(move(input), Entry[TextView])
  of Ok(row):
    assert row.id == -23
    assert row.name.sharesInput
    let slice = row.name.chars
    assert cast[uint](addr slice[0]) == expected
    assert $row.name == "a long unescaped string"
    assert row.tags.len == 3 and row.tags[0].isNone
    assert row.tags[1].get(default(TextView)).sharesInput
    let escaped = row.tags[2].get(default(TextView))
    assert not escaped.sharesInput and $escaped == "a\tb"
    assert toJson(row).get("") == """{"name":"a long unescaped string","id":-23,"tags":[null,"","a\tb"]}"""
  of Err(e): assert false, e.message
check()

# A view outlives the reader. A caller retaining the input can change its own
# string without modifying the source now held by the view.
proc retain(): TextView =
  var text = "\"stable long UTF-8: Юникод\""
  let parsed = fromJsonView(text, TextView)
  text[1] = 'X'
  assert text[1] == 'X'
  result = parsed.get(default(TextView))
let retained = retain()
assert retained.sharesInput and $retained == "stable long UTF-8: Юникод"
assert toJson(retained).get("") == "\"stable long UTF-8: Юникод\""
let inline = fromJsonView("\"ok\"", TextView).get(default(TextView))
assert inline.sharesInput and inline.chars[1] == 'k'
assert default(TextView).chars.len == 0
let copied = fromJson("\"owned\"", TextView).get(default(TextView))
assert not copied.sharesInput and $copied == "owned"
let escaped = fromJsonView("\"\\uD83C\\uDF0D \\u03bb\\n\\\\\\\"\"", TextView).get(default(TextView))
assert not escaped.sharesInput and $escaped == "🌍 λ\n\\\""
let denied = fromJsonView("""{"name":"x","id":1,"tags":[null,"m\tn"]}""",
                          Entry[TextView], copyEscapes = false).error(default(SerdeError))
assert denied.kind == unsupportedValue and denied.path == "/tags/1"
let unknown = """{"\u006eame":"ok","extra":{"v":[false,42.5e-2,null]},"id":9,"tags":[]}"""
let row = fromJsonView(unknown, Entry[TextView], copyEscapes = false)
assert row.isOk and row.get(default(Entry[TextView])).name.sharesInput
assert fromJsonView("[\"x\",\"x\"]", seq[string]).get(@[]) == @["x", "x"]
assert fromJsonView(" -9223372036854775808 ", int64).get(0) == low(int64)
assert fromJsonView("9223372036854775808", int64).error(default(SerdeError)).kind == outOfRange
assert fromJsonView("01", int).error(default(SerdeError)).kind == invalidSyntax
assert fromJsonView("2.5", int).error(default(SerdeError)).kind == wrongType
assert fromJsonView("null 42", Opt[TextView]).error(default(SerdeError)).kind == trailingData
assert fromJsonView("\"ok\"\0", TextView).isErr
assert fromJsonView("\"\xFF\"", TextView).error(default(SerdeError)).kind == invalidValue
for bad in ["\"", "\"x\\", "\"\\b", "\"\\z\"", "\"\\u12\"", "\"\\uABCF\\uD800\"", "\"\\udc00\"",
            "\"\\uD800\\u0000\"", "\"a\n\"", "\"a\0\""]:
  assert fromJsonView(bad, TextView).error(default(SerdeError)).kind == invalidSyntax
