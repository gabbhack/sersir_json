## Nimony plugin. Quote a schema literal once, without changing the handling
## of invalid UTF-8: an omitted field must not fail the whole record.
{.feature: "staticContracts".}
import plugins
import std/unicode
include escapechars

func fragment(name: string): string =
  if validateUtf8(name) != -1: return ""
  result = ",\""
  for c in name:
    if c < ' ' or c == '"' or c == '\\':
      let code = escapeCode(c)
      result.add '\\'
      result.add code
      if code == 'u':
        result.add "00"
        result.add digits[ord(c) shr 4]
        result.add digits[ord(c) and 15]
    else: result.add c
  result.add "\":"

proc expand(key: NifCursor): NifBuilder =
  if key.kind != StrLit: return deferExpansion()
  result = createTree()
  result.addStrLit fragment(key.stringValue)

saveTree expand(callArgs(loadPluginInput()))
