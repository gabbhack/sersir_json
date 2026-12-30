## JSON number grammar and typed conversion. Included by views.nim so even
## skipped tokens and numbers split across stream reads share this grammar.
func digits(d: var ViewReader) {.raises: SerdeFailure.} =
  let first = d.pos
  while d.pos >= 0 and d.pos < d.input.len and d.input[d.pos] in {'0'..'9'}: inc d.pos
  if d.pos == first: reject(invalidSyntax, "expected digit")

func firstDigit(d: var ViewReader): int {.inline, raises: SerdeFailure.} =
  if d.pos < 0 or d.pos >= d.input.len: reject(invalidSyntax, "expected digit")
  if d.input[d.pos] == '-': inc d.pos
  let i = d.pos
  if i < 0 or i >= d.input.len or d.input[i] notin {'0'..'9'}: reject(invalidSyntax, "expected digit")
  if d.input[i] == '0' and i + 1 < d.input.len and d.input[i + 1] in {'0'..'9'}:
    reject(invalidSyntax, "leading zero")
  result = i

func exponent(d: var ViewReader) {.raises: SerdeFailure.} =
  inc d.pos
  if d.pos >= 0 and d.pos < d.input.len and d.input[d.pos] in {'+', '-'}: inc d.pos
  d.digits()

func suffix(d: var ViewReader) {.raises: SerdeFailure.} =
  if d.pos >= 0 and d.pos < d.input.len and d.input[d.pos] == '.':
    inc d.pos
    d.digits()
  if d.pos >= 0 and d.pos < d.input.len and d.input[d.pos] in {'e', 'E'}:
    d.exponent()

func number(d: var ViewReader) {.raises: SerdeFailure.} =
  discard d.firstDigit()
  d.digits()
  d.suffix()
  d.checkTokenEnd()

template accumulate(input: openArray[char]; i: var int; n: var uint64) =
  # Keep both the cursor and the accumulator in locals on the native backend.
  # The caller checks the number of digits before using the wrapped value.
  while i >= 0 and i < input.len:
    let digit = uint64(ord(input[i])) - uint64(ord('0'))
    if digit > 9'u64: break
    n = n * 10'u64 + digit
    inc i

func integer[I: int64|uint64](d: var ViewReader; t: typedesc[I]): I {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: d.unexpectedValue(c, "expected integer")
  let negative = c == '-'
  let first = d.firstDigit()
  var i = first
  var n = 0'u64
  accumulate(d.input, i, n)
  d.pos = i
  if i >= 0 and i < d.input.len and d.input[i] in {'.', 'e', 'E'}:
    d.suffix() # Validate the syntax and token boundary before reporting the type mismatch.
    d.checkTokenEnd()
    reject(wrongType, "expected integer")
  d.checkTokenEnd()
  # Unsigned arithmetic wraps. Every 19-digit magnitude fits; for 20 digits
  # compare the original spelling, not the possibly wrapped accumulator.
  when I is uint64:
    if negative: reject(outOfRange, "negative unsigned integer")
    if i - first >= 20:
      const largest = "18446744073709551615"
      if i - first > largest.len: reject(outOfRange, "integer outside uint64")
      let spelling = d.input.toOpenArray(first, i - 1)
      for j in 0 ..< min(spelling.len, largest.len):
        if spelling[j] < largest[j]: break
        if spelling[j] > largest[j]: reject(outOfRange, "integer outside uint64")
    result = n
  else:
    if i - first > 19 or n > uint64(high(int64)):
      if i - first == 19 and negative and n == uint64(high(int64)) + 1'u64: return low(int64)
      reject(outOfRange, "integer outside int64")
    result = if negative: -int64(n) else: int64(n)

func readInt*(d: var ViewReader): int64 {.raises: SerdeFailure.} = d.integer(int64)
func readUInt*(d: var ViewReader): uint64 {.raises: SerdeFailure.} = d.integer(uint64)

func readFloat*[F: SomeFloat](d: var ViewReader; t: typedesc[F]): F {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: d.unexpectedValue(c, "expected number")
  let start = d.pos
  let first = d.firstDigit()
  var i = first
  var mantissa = 0'u64
  accumulate(d.input, i, mantissa)
  let whole = i - first
  var scale = 0
  if i >= 0 and i < d.input.len and d.input[i] == '.':
    inc i
    let fraction = i
    accumulate(d.input, i, mantissa)
    scale = i - fraction
    if scale == 0: reject(invalidSyntax, "expected digit")
  d.pos = i
  let hasExp = i >= 0 and i < d.input.len and d.input[i] in {'e', 'E'}
  if hasExp:
    d.exponent()
  d.checkTokenEnd()
  # Both operands must be exactly representable. One division in the
  # destination precision then rounds once, even for float32.
  const powers = [1'i64, 10, 100, 1000, 10000, 100000, 1000000, 10000000,
    100000000, 1000000000, 10000000000, 100000000000, 1000000000000,
    10000000000000, 100000000000000, 1000000000000000, 10000000000000000,
    100000000000000000, 1000000000000000000]
  # A 19-digit accumulator cannot wrap uint64. Limit its value to the
  # exact integer range and the divisor to an exactly representable power
  # of ten (5^10 fits in 24 bits, 5^18 in 53).
  const maxMantissa = when F is float32: 1'u64 shl 24 else: 1'u64 shl 53
  const maxScale = when F is float32: 10 else: powers.len - 1
  if not hasExp and scale >= 0 and scale <= maxScale and whole + scale <= 19 and mantissa <= maxMantissa:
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
