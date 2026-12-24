## JSON number grammar and typed conversion. Included by views.nim so even
## skipped tokens and numbers split across stream reads share this grammar.
proc digits(d: var ViewReader) {.raises: SerdeFailure.} =
  let first = d.pos
  while d.pos < d.input.len and d.input[d.pos] in {'0'..'9'}: inc d.pos
  if d.pos == first: reject(invalidSyntax, "expected digit")

proc firstDigit(d: var ViewReader): int {.inline, raises: SerdeFailure.} =
  # The caller has seen a minus or a digit.
  if d.input[d.pos] == '-': inc d.pos
  let i = d.pos
  if i == d.input.len or d.input[i] notin {'0'..'9'}: reject(invalidSyntax, "expected digit")
  if d.input[i] == '0' and i + 1 < d.input.len and d.input[i + 1] in {'0'..'9'}:
    reject(invalidSyntax, "leading zero")
  result = i

proc suffix(d: var ViewReader) {.raises: SerdeFailure.} =
  if d.pos < d.input.len and d.input[d.pos] == '.':
    inc d.pos
    d.digits()
  if d.pos < d.input.len and d.input[d.pos] in {'e', 'E'}:
    inc d.pos
    if d.pos < d.input.len and d.input[d.pos] in {'+', '-'}: inc d.pos
    d.digits()

proc number(d: var ViewReader) {.raises: SerdeFailure.} =
  discard d.firstDigit()
  d.digits()
  d.suffix()

template accumulate(input: openArray[char]; i: var int; n: var uint64) =
  # Keep both the cursor and the accumulator in locals on the native backend.
  # The caller checks the number of digits before using the wrapped value.
  while i < input.len:
    let digit = uint64(ord(input[i])) - uint64(ord('0'))
    if digit > 9'u64: break
    n = n * 10'u64 + digit
    inc i

proc integer[I: int64|uint64](d: var ViewReader; t: typedesc[I]): I {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: reject(wrongType, "expected integer")
  let negative = c == '-'
  let first = d.firstDigit()
  var i = first
  var n = 0'u64
  when defined(amd64) or defined(i386) or defined(littleEndian):
    # Check eight ASCII digits together: subtract '0' and add 0x80 - (ord('9')+1).
    # The first out-of-range byte sets a high bit in at least one result.
    # Fold the little-endian lanes into four pairs, then two groups of four.
    if d.input.len - i >= 8:
      var word = 0'u64
      copyMem(addr word, addr d.input[i], 8)
      let x = word - 0x3030303030303030'u64
      if ((x or (word + 0x4646464646464646'u64)) and 0x8080808080808080'u64) == 0:
        let pairs = ((x * 10'u64) + (x shr 8)) and 0x00ff00ff00ff00ff'u64
        let quads = ((pairs * 100'u64) + (pairs shr 16)) and 0x0000ffff0000ffff'u64
        n = (quads and 0xffff'u64) * 10000'u64 + (quads shr 32)
        i += 8
  accumulate(d.input, i, n)
  d.pos = i
  if i < d.input.len and d.input[i] in {'.', 'e', 'E'}:
    d.suffix() # Validate the syntax before reporting the type mismatch.
    reject(wrongType, "expected integer")
  # Unsigned arithmetic wraps. Every 19-digit magnitude fits; for 20 digits
  # compare the original spelling, not the possibly wrapped accumulator.
  when I is uint64:
    if negative: reject(outOfRange, "negative unsigned integer")
    if i - first >= 20:
      const largest = "18446744073709551615"
      if i - first > 20 or cmpMem(addr d.input[first], readRawData(largest), 20) > 0:
        reject(outOfRange, "integer outside uint64")
    result = n
  else:
    if i - first > 19 or n > uint64(high(int64)):
      if i - first == 19 and negative and n == uint64(high(int64)) + 1'u64: return low(int64)
      reject(outOfRange, "integer outside int64")
    result = if negative: -int64(n) else: int64(n)

proc readInt*(d: var ViewReader): int64 {.raises: SerdeFailure.} = d.integer(int64)
proc readUInt*(d: var ViewReader): uint64 {.raises: SerdeFailure.} = d.integer(uint64)

proc readFloat*[F: SomeFloat](d: var ViewReader; t: typedesc[F]): F {.raises: SerdeFailure.} =
  if d.peek() notin {'-', '0'..'9'}: reject(wrongType, "expected number")
  let start = d.pos
  let first = d.firstDigit()
  var i = first
  var mantissa = 0'u64
  accumulate(d.input, i, mantissa)
  let whole = i - first
  var scale = 0
  if i < d.input.len and d.input[i] == '.':
    inc i
    let fraction = i
    accumulate(d.input, i, mantissa)
    scale = i - fraction
    if scale == 0: reject(invalidSyntax, "expected digit")
  d.pos = i
  # Both operands must be exactly representable. One division in the
  # destination precision then rounds once, even for float32.
  const powers = [1'i64, 10, 100, 1000, 10000, 100000, 1000000, 10000000,
    100000000, 1000000000, 10000000000, 100000000000, 1000000000000,
    10000000000000, 100000000000000, 1000000000000000]
  let maxDigits = if sizeof(F) == 4: 7 else: 15
  if i < d.input.len and d.input[i] in {'e', 'E'}:
    d.suffix()
  elif whole + scale <= maxDigits:
    when F is float32:
      let value = float32(int64(mantissa)) / float32(powers[scale])
      return if start == first: F(value) else: F(-value)
    else:
      let value = float64(int64(mantissa)) / float64(powers[scale])
      return if start == first: F(value) else: F(-value)
  when F is float32:
    var n = 0.0'f32
    if parseFloat(toOpenArray(d.input, start, d.pos - 1), n) != d.pos - start or
        not (float64(n) > NegInf and float64(n) < Inf):
      reject(outOfRange, "number outside float range")
    result = F(n)
  else:
    var n = 0.0'f64
    if parseFloat(toOpenArray(d.input, start, d.pos - 1), n) != d.pos - start or
        not (n > NegInf and n < Inf):
      reject(outOfRange, "number outside float range")
    result = F(n)
