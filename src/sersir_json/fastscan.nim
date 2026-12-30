## Opt-in optimized scanner. Unlike the checked block implementation, this
## module uses raw loads. The caller provides a bounded range. Every wide load
## requires at least that many bytes left in the same range, including tails.
{.feature: "staticContracts".}
import sersir_json/scan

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
static inline unsigned sersir_stops(__m128i x) {
  const __m128i q = _mm_cmpeq_epi8(x, _mm_set1_epi8(34));
  const __m128i b = _mm_cmpeq_epi8(x, _mm_set1_epi8(92));
  const __m128i c = _mm_cmpeq_epi8(_mm_min_epu8(x, _mm_set1_epi8(31)), x);
  return (unsigned)_mm_movemask_epi8(_mm_or_si128(_mm_or_si128(q, b), c));
}
""".}
  when defined(sersirJsonSimdfony):
    from simdfony/bytes import scanUntil2OrBelowWith
    import simdfony/execution
    {.emit: """
/* n is a multiple of 16. Reduce high bits only once, excluding bytes after the stop. */
static inline unsigned sersir_prefix(const void *src, unsigned n, unsigned *high) {
  const char *p = (const char *)src;
  __m128i seen = _mm_setzero_si128();
  for (unsigned i = 0; i < n; i += 16) {
    const __m128i x = _mm_loadu_si128((const __m128i_u *)(p + i));
    const unsigned stop = sersir_stops(x);
    if (stop) {
      const unsigned j = __builtin_ctz(stop);
      *high = _mm_movemask_epi8(seen) | (_mm_movemask_epi8(x) & ((1u << j) - 1));
      return i + j;
    }
    seen = _mm_or_si128(seen, x);
  }
  *high = _mm_movemask_epi8(seen);
  return n;
}
""".}
    func scanPrefix16(p: pointer; n: uint32; high: var uint32): uint32 {.importc: "sersir_prefix", nodecl.}
  else:
    {.emit: """
static inline unsigned sersir_scan16(const void *p) {
  const __m128i x = _mm_loadu_si128((const __m128i_u *)p);
  return sersir_stops(x) | ((unsigned)_mm_movemask_epi8(x) << 16);
}
""".}
    func scan16(p: pointer): uint32 {.importc: "sersir_scan16", nodecl.}

func scanRaw(text: openArray[char]; first: int; nonAscii: var bool): int =
  ## Return the exclusive end of an unescaped run. Only report high bytes
  ## within the run, never in the next token or outside the supplied slice.
  var i = first
  var seen = 0'u64
  when declared(scanPrefix16):
    # A long input can contain many short tokens. Only dispatch after a full run.
    if i >= 0 and i <= text.len - 16:
      let n = min(2048, text.len - i) and not 15
      var high = 0'u32
      let count = int(scanPrefix16(addr text[i], uint32(n), high))
      if count < n:
        nonAscii = high != 0
        return i + count
      i += n
      if i <= text.len - 128:
        let run = scanUntil2OrBelowWith(max256, text, i, byte('"'), byte('\\'), 32'u8)
        if run.stop >= i and run.stop <= text.len:
          nonAscii = high != 0 or run.nonAscii
          return run.stop
      if high != 0: seen = highBits
  elif declared(scan16):
    if text.len - i >= 32:
      var high = 0'u32
      while i >= 0 and i <= text.len - 16:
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
  while i >= 0 and i <= text.len - 16:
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
  while i >= 0 and i <= text.len - 8:
    var word = 0'u64
    copyMem(addr word, addr text[i], sizeof(word))
    let mask = special(word)
    if mask != 0: stop(word, mask)
    seen = seen or word
    i += 8
  while i >= 0 and i < text.len:
    let c = text[i]
    if c < ' ' or c == '"' or c == '\\': break
    seen = seen or uint64(ord(c))
    inc i
  nonAscii = (seen and highBits) != 0
  result = i

func scanRun*(text: openArray[char]; first: int; nonAscii: var bool): int
    {.requires: first >= 0 and first <= text.len,
      ensures: result >= first and result <= text.len.} =
  result = first
  # The compiler cannot reason about the return of a C intrinsic. Check
  # the result at the boundary, not the contents of the opaque loads.
  let last = scanRaw(text, first, nonAscii)
  if last >= first and last <= text.len: return last
  result = scan.scanRun(text, first, nonAscii)
