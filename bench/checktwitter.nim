## Independent of the adapter being timed. Object order may change, array order
## must not, and the fixture's 18-digit IDs must never pass through a float.
import std/[algorithm, cmdline, json, strutils]

proc canonical(node: JsonNode): string =
  case node.kind
  of JObject:
    var fields: seq[string] = @[]
    for key, value in node.pairs:
      fields.add escapeJson(key) & ":" & canonical(value)
    fields.sort()
    result = "{" & fields.join(",") & "}"
  of JArray:
    var items: seq[string] = @[]
    for value in node.items: items.add canonical(value)
    result = "[" & items.join(",") & "]"
  of JString: result = escapeJson(node.getStr())
  of JBool: result = $node.getBool()
  of JNull: result = "null"
  of JInt:
    let id = node.getInt(low(int64))
    if id == low(int64): panic "unexpected integer outside the Twitter fixture's range"
    result = $id
  of JFloat: result = $node.getFloat()

proc document(path: string): string =
  var tree = parseFile(path)
  if tree.hasError: panic tree.errorMsg
  result = canonical(tree.root)

if paramCount() != 2 or document(paramStr(1)) != document(paramStr(2)):
  panic "Twitter output differs from input"
