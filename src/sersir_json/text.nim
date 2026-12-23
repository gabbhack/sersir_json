## Find quotes, backslashes and control bytes without requiring a padded input.
import std/unicode
import sersir/protocol

const highBits = 0x8080808080808080'u64

func special(word: uint64): uint64 {.inline.} =
  # A subtraction sets the high bit for bytes < 32 or, after XOR, equal
  # to a delimiter. A borrow can flag a later byte but never an earlier
  # byte in little-endian order. Both delimiters are ASCII.
  const ones = 0x0101010101010101'u64
  let control = word - 32'u64 * ones
  let quote = (word xor (34'u64 * ones)) - ones
  let slash = (word xor (92'u64 * ones)) - ones
  result = (control or quote or slash) and not word and highBits

when defined(amd64):
  func ctz64(x: uint64): int32 {.intrinsic: "Ctz", noSideEffect.}

# SSE2 is part of the amd64 baseline. The native backend has no C intrinsics;
# keep the bounded word scanner below for it and for short spans and tails.
when defined(amd64) and not defined(nimNativeBackend) and not defined(sersirJsonNoSimd):
  {.emit: """
#include <emmintrin.h>
static inline unsigned sersir_scan16(const void *p) {
  const __m128i x = _mm_loadu_si128((const __m128i *)p);
  const __m128i q = _mm_cmpeq_epi8(x, _mm_set1_epi8(34));
  const __m128i b = _mm_cmpeq_epi8(x, _mm_set1_epi8(92));
  const __m128i c = _mm_cmpeq_epi8(_mm_min_epu8(x, _mm_set1_epi8(31)), x);
  const __m128i m = _mm_or_si128(_mm_or_si128(q, b), c);
  return (unsigned)_mm_movemask_epi8(m) | ((unsigned)_mm_movemask_epi8(x) << 16);
}
""".}
  func scan16(p: pointer): uint32 {.importc: "sersir_scan16", nodecl.}

func scanRun*(text: openArray[char]; first: int; nonAscii: var bool): int =
  ## Return the exclusive end of an unescaped run. Only report high bytes
  ## within the run, never in the next token or outside the supplied slice.
  var i = first
  var seen = 0'u64
  when declared(scan16):
    if text.len - i >= 32:
      var high = 0'u32
      while text.len - i >= 16:
        let masks = scan16(addr text[i])
        let stop = masks and 65535'u32
        let upper = masks shr 16
        if stop != 0:
          let offset = int(ctz64(uint64(stop)))
          nonAscii = (high or (upper and ((1'u32 shl offset) - 1))) != 0
          return i + offset
        high = high or upper
        i += 16
      if high != 0: seen = highBits
  template stop(word, mask: uint64) =
    when defined(amd64):
      # mask is nonzero. The delimiter is ASCII, so masking up to its
      # high bit also excludes every high byte in the following token.
      let bit = int(ctz64(mask))
      nonAscii = ((seen or (word and ((1'u64 shl bit) - 1))) and highBits) != 0
      return i + (bit shr 3)
    else: break
  while text.len - i >= 16:
    var a, b = 0'u64
    copyMem(addr a, addr text[i], sizeof(a))
    copyMem(addr b, addr text[i + 8], sizeof(b))
    let x = special(a)
    let y = special(b)
    if (x or y) != 0:
      if x != 0: stop(a, x)
      seen = seen or a
      i += 8
      stop(b, y)
    seen = seen or a or b
    i += 16
  while text.len - i >= 8:
    var word = 0'u64
    copyMem(addr word, addr text[i], sizeof(word))
    let mask = special(word)
    if mask != 0: stop(word, mask)
    seen = seen or word
    i += 8
  while i < text.len:
    let c = text[i]
    if c < ' ' or c == '"' or c == '\\': break
    seen = seen or uint64(ord(c))
    inc i
  nonAscii = (seen and highBits) != 0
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
            (n == 0 or cmpMem(addr text[start + 1], readRawData(names[i]), n) == 0):
          if n > limit: reject(outOfRange, "string byte limit exceeded")
          pos = start + n + 3
          return i
      result = -1
