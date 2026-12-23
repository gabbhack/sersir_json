## Find quotes, backslashes and control bytes without requiring a padded input.
import std/unicode
import sersir/protocol

func special(word: uint64): uint64 {.inline.} =
  # A subtraction sets the high bit for bytes < 32 or, after XOR, equal
  # to a delimiter. Borrow can flag a later byte too, so use the mask only
  # to decide whether to inspect this word. Both delimiters are ASCII.
  const
    ones = 0x0101010101010101'u64
    highBits = 0x8080808080808080'u64
  let control = word - 32'u64 * ones
  let quote = (word xor (34'u64 * ones)) - ones
  let slash = (word xor (92'u64 * ones)) - ones
  result = (control or quote or slash) and not word and highBits

func scanRun*(text: openArray[char]; first: int; nonAscii: var bool): int =
  ## Return the exclusive end of an unescaped run. Only report high bytes
  ## within the run, never in the next token or outside the supplied slice.
  var i = first
  var seen = 0'u64
  while text.len - i >= 16:
    var a, b = 0'u64
    copyMem(addr a, addr text[i], sizeof(a))
    copyMem(addr b, addr text[i + 8], sizeof(b))
    if (special(a) or special(b)) != 0: break
    seen = seen or a or b
    i += 16
  if text.len - i >= 8:
    var word = 0'u64
    copyMem(addr word, addr text[i], sizeof(word))
    if special(word) == 0:
      seen = seen or word
      i += 8
  while i < text.len:
    let c = text[i]
    if c < ' ' or c == '"' or c == '\\': break
    seen = seen or uint64(ord(c))
    inc i
  nonAscii = (seen and 0x8080808080808080'u64) != 0
  result = i

proc checkUtf8*(text: openArray[char]) {.raises: SerdeFailure.} =
  if validateUtf8(text) != -1: reject(invalidValue, "invalid UTF-8")

when not defined(sersirJsonOwnedKeys):
  import sersir/keys

  func lookup*(key: openArray[char]; names: openArray[string]): FieldKey {.inline.} =
    # Small records: reject candidates by length before comparing bytes.
    # Keep binary search for wide records and owned fallback for unknown names.
    if names.len <= 8:
      for i in 0 ..< names.len:
        if names[i].len == key.len and
            (key.len == 0 or cmpMem(addr key[0], readRawData(names[i]), key.len) == 0):
          return ByIndex(index: i)
      var name = ""
      name.add key
      return ByName(name: move(name))
    result = matchField(key, names)
