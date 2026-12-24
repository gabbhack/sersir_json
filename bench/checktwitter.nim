## Independent of the adapter being timed. Object order may change, array order
## must not, and the fixture's 18-digit IDs must never pass through a float.
import std/[algorithm, json, strutils]
import strictjson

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

proc document*(text: string; normalized: var string): bool =
  if not validJson(text): return false
  var tree = parseJson(text)
  if tree.hasError: return false
  normalized = canonical(tree.root)
  result = true

when isMainModule:
  import std/[cmdline, syncio]
  var expected, actual: string = ""
  try:
    if paramCount() != 2 or not document(readFile(paramStr(1)), expected) or
        not document(readFile(paramStr(2)), actual) or expected != actual:
      panic "Twitter output is invalid JSON or differs from input"
  except ErrorCode as e: panic $e
