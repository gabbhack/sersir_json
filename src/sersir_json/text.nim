import std/unicode
import sersir/protocol
when defined(sersirJsonFastScan):
  import sersir_json/fastscan
  export fastscan
else:
  import sersir_json/scan
  export scan

func checkUtf8*(text: openArray[char]) {.raises: SerdeFailure.} =
  if validateUtf8(text) != -1: reject(invalidValue, "invalid UTF-8")

when not defined(sersirJsonOwnedKeys):
  import sersir/keys

  func lookup*(key: openArray[char]; names: openArray[string]): FieldKey {.inline.} =
    result = matchField(key, names)

  when declared(plannedIndex):
    export plannedIndex, PlanEnd, PlanSkipped, PlanUnknown

    func ownedKey*(key: openArray[char]): string =
      result = ""
      result.add key

    proc expectedKey*(text: openArray[char]; pos: var int; limit: int;
        names: openArray[string]; i: int): int {.inline, raises: SerdeFailure.} =
      # Only ASCII identifiers have hints. Match the entire quoted name and
      # colon in this slice. No speculative advance or lookahead refill.
      if i >= 0:
        let n = names[i].len
        var start = pos
        if text.len - start < n + 3: return -1
        # After a comma, indentation may precede the opening quote.
        # Stay inside this refill and leave pos unchanged on a miss.
        if text[start] != '"':
          while start < text.len and text[start] in {' ', '\t', '\r', '\n'}: inc start
          if text.len - start < n + 3 or text[start] != '"': return -1
        if text[start + n + 1] == '"' and text[start + n + 2] == ':' and
            text.toOpenArray(start + 1, start + n) == names[i].toOpenArray():
          if n > limit: reject(outOfRange, "string byte limit exceeded")
          pos = start + n + 3
          return i
      result = -1
