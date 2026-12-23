## Strict in-memory JSON. The cursor borrows input, never a lexer token.
import std/[parseutils, unicode]
import sersir
import sersir/keys
include boundary

type
  TextView* = object
    text: string # retained COW source or an owned decoded string
    first, count: int
    shared: bool
  ViewReader = object
    input: openArray[char]
    limits: DecodeLimits
    # Generic entry points construct this cursor in the caller.
    pos: int = 0
    depth: int = 0
    lend: bool = false
    case retained: bool
    of true:
      backing: string
      copyEscapes: bool
    else: discard
  Token = object
    case escaped: bool
    of false: part: TextSpan
    of true: decoded: string

func len*(v: TextView): int = v.count
func sharesInput*(v: TextView): bool =
  ## A range of the original text, not a decoded string. Inline strings copy.
  v.shared

func chars*(v {.byref.}: TextView): openArray[char] {.readonlyView.} =
  ## Read-only UTF-8 bytes. The view must outlive the slice.
  result = toOpenArray(v.text, v.first, v.first + v.count - 1)

func `$`*(v: TextView): string =
  ## Return the field alone, without retaining its containing document.
  if not v.shared: return v.text
  result = ""
  result.add v.chars

func textView*(text: sink string): TextView =
  result = TextView(count: text.len, text: text)

proc serialize*[S: Serializer](s: var S; v: TextView) {.untyped, raises: SerdeFailure.} =
  when compiles(s.writePlainText(v.chars)):
    if v.shared:
      # Only scanText can construct a shared view. No escapes, controls,
      # unvalidated bytes or surrounding quotes are present in this range.
      s.writePlainText(v.chars)
      return
  serialize(s, v.chars)

proc peek(d: var ViewReader): char =
  while d.pos < d.input.len:
    let c = d.input[d.pos]
    if c notin {' ', '\t', '\r', '\n'}: return c
    inc d.pos
  result = '\0'

proc expect(d: var ViewReader; c: char; kind = invalidSyntax) {.raises: SerdeFailure.} =
  if d.peek() != c: reject(kind, "expected " & $c)
  inc d.pos

proc keyword(d: var ViewReader; word: string) {.raises: SerdeFailure.} =
  for c in word:
    if d.pos >= d.input.len or d.input[d.pos] != c:
      reject(invalidSyntax, "invalid JSON keyword")
    inc d.pos

proc hex4(d: var ViewReader): int {.raises: SerdeFailure.} =
  result = 0
  for i in 0 ..< 4:
    if d.pos >= d.input.len: reject(invalidSyntax, "truncated Unicode escape")
    let c = d.input[d.pos]
    inc d.pos
    result = result * 16
    case c
    of '0'..'9': result += ord(c) - ord('0')
    of 'a'..'f': result += ord(c) - ord('a') + 10
    of 'A'..'F': result += ord(c) - ord('A') + 10
    else: reject(invalidSyntax, "invalid Unicode escape")

proc countBytes(remaining: var int; n: int) {.inline, raises: SerdeFailure.} =
  if n > remaining: reject(outOfRange, "string byte limit exceeded")
  remaining -= n

proc escape(d: var ViewReader; buf: var string; keep: bool; remaining: var int) {.raises: SerdeFailure.} =
  if d.pos >= d.input.len: reject(invalidSyntax, "truncated escape")
  let c = d.input[d.pos]
  inc d.pos
  template emit(value: untyped) =
    when value is Rune: remaining.countBytes(size(value))
    else: remaining.countBytes(1)
    if keep: buf.add value
  case c
  of '"', '\\', '/': emit c
  of 't': emit '\t'
  of 'n': emit '\n'
  of 'r': emit '\r'
  of 'b': emit '\b'
  of 'f': emit '\f'
  of 'u':
    var code = d.hex4()
    if code in 0xd800 .. 0xdbff:
      d.keyword("\\u")
      let low = d.hex4()
      if low notin 0xdc00 .. 0xdfff: reject(invalidSyntax, "expected low surrogate")
      code = 0x10000 + (code - 0xd800) * 1024 + (low - 0xdc00)
    elif code in 0xdc00 .. 0xdfff: reject(invalidSyntax, "unexpected low surrogate")
    emit Rune(code)
  else: reject(invalidSyntax, "invalid escape")

proc scanText(d: var ViewReader; keep: bool): Token {.raises: SerdeFailure.} =
  # Without `keep`, still validate every escape, but never build decoded text.
  d.expect('"', wrongType)
  let first = d.pos
  var start = first
  var remaining = d.limits.maxStringBytes
  var buf = ""
  while d.pos < d.input.len:
    let c = d.input[d.pos]
    inc d.pos
    if c < ' ': reject(invalidSyntax, "unescaped control character")
    if c != '"' and c != '\\': continue
    let n = d.pos - start - 1
    remaining.countBytes(n)
    block:
      let chunk = d.input.toOpenArray(start, start + n - 1)
      if validateUtf8(chunk) != -1: reject(invalidValue, "invalid UTF-8")
      if c == '"' and first == start:
        return Token(escaped: false, part: span(d.input, first, n))
      if keep: buf.add chunk
    if c == '"': return Token(escaped: true, decoded: move(buf))
    d.escape(buf, keep, remaining)
    start = d.pos
  reject(invalidSyntax, "unterminated string")

proc plain(d: var ViewReader): TextSpan {.raises: SerdeFailure.} =
  let token = d.scanText(false)
  if token.escaped: reject(unsupportedValue, "escaped text requires a copy")
  result = token.part

proc applyChars*[R](d: var ViewReader;
    consume: proc (text: openArray[char]): R {.raises: SerdeFailure.}): R {.raises: SerdeFailure.} =
  let token = d.scanText(true)
  if token.escaped: result = consume(token.decoded)
  else: result = consume(d.input.slice(token.part))

proc readTextSpan*(d: var ViewReader): TextSpan {.raises: SerdeFailure.} =
  if not d.lend: reject(unsupportedValue, "TextSpan requires fromJsonBorrowed")
  result = d.plain()

proc readString*(d: var ViewReader): string {.raises: SerdeFailure.} =
  let token = d.scanText(true)
  if token.escaped: return token.decoded
  result = ""
  result.add d.input.slice(token.part)

proc deserialize*[D: Deserializer](d: var D; t: typedesc[TextView]): TextView {.untyped, raises: SerdeFailure.} =
  when D is ViewReader:
    if d.retained:
      discard d.peek()
      let first = d.pos + 1
      let token = d.scanText(d.copyEscapes)
      if not token.escaped:
        return TextView(shared: true, text: d.backing, first: first, count: token.part.len)
      if not d.copyEscapes: reject(unsupportedValue, "escaped text requires a copy")
      return textView(token.decoded)
  result = textView(d.readString())

proc readBool*(d: var ViewReader): bool {.raises: SerdeFailure.} =
  case d.peek()
  of 't': d.keyword("true"); result = true
  of 'f': d.keyword("false"); result = false
  else: reject(wrongType, "expected boolean")

proc readPresence*(d: var ViewReader): bool {.raises: SerdeFailure.} =
  result = d.peek() != 'n'
  if not result: d.keyword("null")

proc digits(d: var ViewReader) {.raises: SerdeFailure.} =
  let first = d.pos
  while d.pos < d.input.len and d.input[d.pos] in {'0'..'9'}: inc d.pos
  if d.pos == first: reject(invalidSyntax, "expected digit")

proc number(d: var ViewReader): bool {.raises: SerdeFailure.} =
  ## Consume a JSON number. Return true for integer syntax only.
  result = true
  if d.input[d.pos] == '-': inc d.pos
  if d.pos < d.input.len and d.input[d.pos] == '0':
    inc d.pos
    if d.pos < d.input.len and d.input[d.pos] in {'0'..'9'}:
      reject(invalidSyntax, "leading zero")
  else: d.digits()
  if d.pos < d.input.len and d.input[d.pos] == '.':
    result = false
    inc d.pos
    d.digits()
  if d.pos < d.input.len and d.input[d.pos] in {'e', 'E'}:
    result = false
    inc d.pos
    if d.pos < d.input.len and d.input[d.pos] in {'+', '-'}: inc d.pos
    d.digits()

proc readInt*(d: var ViewReader): int64 {.raises: SerdeFailure.} =
  if d.peek() notin {'-', '0'..'9'}: reject(wrongType, "expected integer")
  let start = d.pos
  if not d.number(): reject(wrongType, "expected integer")
  var n = 0'i64
  if parseBiggestInt(toOpenArray(d.input, start, d.pos-1), n) < 0:
    reject(outOfRange, "integer outside int64")
  result = n

proc readUInt*(d: var ViewReader): uint64 {.raises: SerdeFailure.} =
  if d.peek() notin {'-', '0'..'9'}: reject(wrongType, "expected integer")
  let start = d.pos
  if not d.number(): reject(wrongType, "expected integer")
  if d.input[start] == '-': reject(outOfRange, "negative unsigned integer")
  var n = 0'u64
  if parseBiggestUInt(toOpenArray(d.input, start, d.pos-1), n) != d.pos-start:
    reject(outOfRange, "integer outside uint64")
  result = n

proc readFloat*[F: SomeFloat](d: var ViewReader; t: typedesc[F]): F {.untyped, raises: SerdeFailure.} =
  if d.peek() notin {'-', '0'..'9'}: reject(wrongType, "expected number")
  let start = d.pos
  discard d.number()
  var n = F(0)
  if parseFloat(toOpenArray(d.input, start, d.pos-1), n) != d.pos-start or
      not (float64(n) > NegInf and float64(n) < Inf):
    reject(outOfRange, "number outside float range")
  result = n

proc finishRead*(d: var ViewReader) {.raises: SerdeFailure.} =
  discard d.peek()
  if d.pos < d.input.len and d.input[d.pos] == '\0': reject(invalidSyntax, "raw NUL in JSON")
  if d.pos != d.input.len: reject(trailingData, "expected end of input")

proc skipKey(d: var ViewReader) {.raises: SerdeFailure.} = discard d.scanText(false)
proc skipScalar(d: var ViewReader) {.raises: SerdeFailure.} =
  case d.peek()
  of '"': discard d.scanText(false)
  of 'n': d.keyword("null")
  of 't', 'f': discard d.readBool()
  of '-', '0'..'9': discard d.number()
  else: reject(invalidSyntax, "expected a JSON value")

type Reader = ViewReader
include framing

# Retain a baseline for adapter conformance and allocation benchmarks.
when not defined(sersirJsonOwnedKeys):
  proc nextKnownField*(d: var ViewReader; index: int; names: openArray[string]): FieldKey {.raises: SerdeFailure.} =
    if not d.more(index, '}'): return NoField()
    let token = d.scanText(true)
    d.expect(':')
    if token.escaped: result = matchField(token.decoded, names)
    else: result = matchField(d.input.slice(token.part), names)

proc checkInput(input: openArray[char]; limits: DecodeLimits) {.raises: SerdeFailure.} =
  limits.checkLimits()
  if input.len > limits.maxInputBytes: reject(outOfRange, "input byte limit exceeded")

proc validateScalar*(input: openArray[char]; limits = DefaultDecodeLimits) {.raises: SerdeFailure.} =
  ## For stream tokens, including arbitrary-precision numbers in skipped fields.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, retained: false)
  d.skipScalar()
  d.finishRead()

proc fromJson*[T: Deserializable[ViewReader]](input: openArray[char]; t: typedesc[T];
    limits = DefaultDecodeLimits): T {.untyped,
    raises: SerdeFailure.} =
  ## Read owned values. Do not retain input or accept span requests.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, retained: false)
  result = closed(decode[ViewReader, T])(d, T)

proc fromJsonView*[T: Deserializable[ViewReader]](input: sink string; t: typedesc[T];
    copyEscapes = true; limits = DefaultDecodeLimits): T {.untyped, raises: SerdeFailure.} =
  ## Share unescaped TextView payloads. Escapes need decoding into separate
  ## storage; pass copyEscapes = false to reject such payloads instead.
  checkInput(input, limits)
  let backing = input
  var d = ViewReader(input: input, limits: limits, retained: true, backing: backing, copyEscapes: copyEscapes)
  result = closed(decode[ViewReader, T])(d, T)

proc fromJsonBorrowed*[T: Deserializable[ViewReader]](input: openArray[char]; t: typedesc[T];
    limits = DefaultDecodeLimits): Borrowed[T,
    char] {.untyped, raises: SerdeFailure.} =
  ## One input borrow. Resolve `TextSpan` fields with `doc[part]`.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, lend: true, retained: false)
  result = closed(decodeBorrowed[char, ViewReader, T])(input, d, T)

proc borrowJsonString*(input: openArray[char]; limits = DefaultDecodeLimits): openArray[char] {.readonlyView,
    raises: SerdeFailure.} =
  ## Exactly one plain JSON string.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, lend: true, retained: false)
  let part = d.plain()
  d.finishRead()
  result = input.slice(part)
