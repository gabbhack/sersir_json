{.feature: "staticContracts".}
import sersir/protocol
when defined(sersirJsonSimdfony):
  when not defined(sersirJsonFastScan):
    {.error: "sersirJsonSimdfony requires sersirJsonFastScan".}
  elif defined(sersirJsonNoSimd):
    {.error: "sersirJsonSimdfony conflicts with sersirJsonNoSimd".}

when defined(sersirJsonSimdfony) and defined(amd64) and not defined(nimNativeBackend):
  from simdfony/utf8 import isValidUtf8
else:
  from std/unicode import validateUtf8
  func isValidUtf8(text: openArray[char]): bool {.inline.} = validateUtf8(text) == -1

when defined(sersirJsonFastScan):
  import sersir_json/fastscan
  export fastscan
else:
  import sersir_json/scan
  export scan

const TokenStops* = {' ', '\t', '\r', '\n', ',', ':', '[', ']', '{', '}', '"'}

func checkUtf8*(text: openArray[char]) {.raises: SerdeFailure.} =
  if not isValidUtf8(text): reject(invalidValue, "invalid UTF-8")

when not defined(sersirJsonOwnedKeys):
  import sersir/keys
  export keys

  func ownedKey*(key: openArray[char]): string =
    result = ""
    result.add key

  func expectedKey*(text: openArray[char]; pos: var int; limit: int;
      names: openArray[string]; hint: SpellingHint): bool {.inline, raises: SerdeFailure.} =
    # Only plain ASCII keys have hints. Match the entire quoted name and
    # colon in this slice. No speculative advance or lookahead refill.
    when defined(sersirNoKeyHint):
      return false
    else:
      if not hint.found or pos < 0 or names.len == 0: return false
      let i = checkedSpelling(hint.id, names.len)
      let n = names[i].len
      var start = pos
      while start < text.len and text[start] in {' ', '\t', '\r', '\n'}: inc start
      if start >= text.len or text[start] != '"': return false
      let stop = start + n + 1
      if stop < 0 or stop + 1 >= text.len: return false
      if text[stop] == '"' and text[stop + 1] == ':' and n > 0 and
          text.toOpenArray(start + 1, start + n) == names[i].toOpenArray() and canHint(names[i]):
        if n > limit: reject(outOfRange, "string byte limit exceeded")
        pos = start + n + 3
        return true
      result = false
