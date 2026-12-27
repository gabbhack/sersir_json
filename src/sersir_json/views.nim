{.feature: "staticContracts".}
## Strict in-memory JSON. The cursor borrows input, never a lexer token.
import std/[parseutils, unicode]
import sersir
import sersir_json/text
include boundary

type
  TextView* = object
    text: string # retained COW source or an owned decoded string
    case shared: bool
    of true: first, count: int
    else: discard
  TextRun = object
    case plain: bool
    of true: first: int
    else: discard
  TextMode = enum
    readOwned, readSpans, readViews
  ViewReader = object
    input: openArray[char]
    limits: DecodeLimits
    # Generic entry points construct this cursor in the caller.
    pos: int = 0
    depth: int = 0
    case mode: TextMode
    of readViews:
      backing: string
      copyEscapes: bool
    else: discard

proc `=copy`(dest: var ViewReader; src: ViewReader) {.error.}
proc `=dup`(src: ViewReader): ViewReader {.error.}

func len*(v: TextView): int =
  if v.shared: result = v.count
  else: result = v.text.len
func sharesInput*(v: TextView): bool =
  ## A range of the original text, not a decoded string. Inline strings copy.
  v.shared

func chars*(v {.byref.}: TextView): openArray[char] {.readonlyView.} =
  ## Read-only UTF-8 bytes. The view must outlive the slice.
  if v.shared: result = toOpenArray(v.text, v.first, v.first + v.count - 1)
  else: result = v.text.toOpenArray()

func `$`*(v: TextView): string =
  ## Return the field alone, without retaining its containing document.
  if not v.shared: return v.text
  result = ""
  result.add v.chars

func textView*(text: sink string): TextView =
  result = TextView(shared: false, text: ensureMove(text))

proc writePlainText[S: Serializer](s: var S; text: openArray[char]) {.raises: SerdeFailure.} =
  serialize(s, text)

proc serialize*[S: Serializer](s: var S; v: TextView) {.raises: SerdeFailure.} =
  # Only scanText can construct a shared view. No escapes, controls,
  # unvalidated bytes or surrounding quotes are present in this range.
  if v.shared: s.writePlainText(v.chars)
  else: serialize(s, v.chars)

func peek(d: var ViewReader): char {.inline, raises: SerdeFailure.} =
  while d.pos >= 0 and d.pos < d.input.len:
    let c = d.input[d.pos]
    if c > ' ': return c
    if c notin {' ', '\t', '\r', '\n'}:
      if c == '\0': reject(invalidSyntax, "raw NUL in JSON")
      return c
    inc d.pos
  result = '\0'

func expect(d: var ViewReader; c: char; kind = invalidSyntax) {.inline, raises: SerdeFailure.} =
  if d.peek() != c: reject(kind, "expected " & $c)
  inc d.pos

func checkTokenEnd(d: var ViewReader) {.inline, raises: SerdeFailure.} =
  if d.pos >= 0 and d.pos < d.input.len:
    let c = d.input[d.pos]
    if c notin TokenStops:
      if c == '\0': reject(invalidSyntax, "raw NUL in JSON")
      reject(invalidSyntax, "unexpected character after token")

func keyword(d: var ViewReader; word: string) {.raises: SerdeFailure.} =
  for c in word:
    if d.pos < 0 or d.pos >= d.input.len or d.input[d.pos] != c:
      reject(invalidSyntax, "invalid JSON keyword")
    inc d.pos

func bareKeyword(d: var ViewReader; word: string) {.inline, raises: SerdeFailure.} =
  d.keyword(word)
  d.checkTokenEnd()

func number(d: var ViewReader) {.raises: SerdeFailure.}

func skipBareScalar(d: var ViewReader) {.raises: SerdeFailure.} =
  case d.peek()
  of 'n': d.bareKeyword("null")
  of 't': d.bareKeyword("true")
  of 'f': d.bareKeyword("false")
  of '-', '0'..'9': d.number()
  else: reject(invalidSyntax, "expected a JSON value")

func unexpectedValue(d: var ViewReader; c: char; expected: string) {.noreturn, raises: SerdeFailure.} =
  case c
  of '"', '[', '{': reject(wrongType, expected)
  of 't', 'f', 'n', '-', '0'..'9':
    d.skipBareScalar()
    reject(wrongType, expected)
  else:
    if c == '\0': reject(invalidSyntax, "unexpected end of input")
    reject(invalidSyntax, "expected a JSON value")

func hex4(d: var ViewReader): int {.raises: SerdeFailure.} =
  result = 0
  for i in 0 ..< 4:
    if d.pos < 0 or d.pos >= d.input.len: reject(invalidSyntax, "truncated Unicode escape")
    let c = d.input[d.pos]
    inc d.pos
    result = result * 16
    case c
    of '0'..'9': result += ord(c) - ord('0')
    of 'a'..'f': result += ord(c) - ord('a') + 10
    of 'A'..'F': result += ord(c) - ord('A') + 10
    else: reject(invalidSyntax, "invalid Unicode escape")

func countBytes(remaining: var int; n: int) {.inline, raises: SerdeFailure.} =
  if n > remaining: reject(outOfRange, "string byte limit exceeded")
  remaining -= n

func unicodeEscape(d: var ViewReader): Rune {.raises: SerdeFailure.} =
  var code = d.hex4()
  if code in 0xd800 .. 0xdbff:
    d.keyword("\\u")
    let low = d.hex4()
    if low notin 0xdc00 .. 0xdfff: reject(invalidSyntax, "expected low surrogate")
    code = 0x10000 + (code - 0xd800) * 1024 + (low - 0xdc00)
  elif code in 0xdc00 .. 0xdfff: reject(invalidSyntax, "unexpected low surrogate")
  result = Rune(code)

func unescape(c: char): char {.inline.} =
  case c
  of '"', '\\', '/': result = c
  of 't': result = '\t'
  of 'n': result = '\n'
  of 'r': result = '\r'
  of 'b': result = '\b'
  of 'f': result = '\f'
  else: result = '\0'

func escaped(d: var ViewReader; keep: bool; decoded: var string; remaining: var int) {.raises: SerdeFailure.} =
  # Batch ordinary runs and short escapes, flushing only for Unicode escapes
  # and full blocks. Validate UTF-8 before consuming the next escape.
  var buf = default(array[512, char])
  var used = 0
  template flush() =
    if keep and used > 0: decoded.add buf.toOpenArray(0, used - 1)
    used = 0
  var high = false
  var start = d.pos
  while d.pos >= 0 and d.pos < d.input.len:
    var c = d.input[d.pos]
    inc d.pos
    if c == '\\' or c == '"':
      remaining.countBytes(d.pos - start - 1)
      if high:
        checkUtf8(d.input.toOpenArray(start, d.pos - 2))
        high = false
      if c == '"':
        flush()
        return
      if d.pos < 0 or d.pos >= d.input.len: reject(invalidSyntax, "truncated escape")
      let code = d.input[d.pos]
      inc d.pos
      if code == 'u':
        let rune = d.unicodeEscape()
        remaining.countBytes(size(rune))
        flush()
        if keep: decoded.add rune
        start = d.pos
        continue
      c = unescape(code)
      if c == '\0': reject(invalidSyntax, "invalid escape")
      remaining.countBytes(1)
      start = d.pos
    elif c < ' ': reject(invalidSyntax, "unescaped control character")
    elif c >= '\x80': high = true
    if used < 0 or used >= buf.len: reject(outOfRange, "invalid string block")
    buf[used] = c
    inc used
    if used == buf.len:
      # At a block boundary continue a long run with the word scanner.
      # Keep the original start for UTF-8 validation across the boundary.
      let first = d.pos
      var tail = false
      if first < 0 or first > d.input.len: reject(invalidSyntax, "invalid escape")
      d.pos = scanRun(d.input, first, tail)
      high = high or tail
      if d.pos - start > remaining: reject(outOfRange, "string byte limit exceeded")
      # Reserve the first block and its long tail together. Leave one block
      # of slack when more escapes follow, never beyond the input slice.
      if keep and decoded.len == 0 and d.pos > first:
        decoded = newStringOfCap(used + min(d.input.len - first, d.pos - first + buf.len))
      flush()
      if keep and d.pos > first: decoded.add d.input.toOpenArray(first, d.pos - 1)
  reject(invalidSyntax, "unterminated string")

func scanText(d: var ViewReader; keep: bool; decoded: var string): TextRun {.raises: SerdeFailure.} =
  # Return the start of a plain slice ending just before the closing quote.
  # Escaped tokens have no offset; validate even when not keeping the bytes.
  let c0 = d.peek()
  if c0 != '"': d.unexpectedValue(c0, "expected \"")
  inc d.pos
  let first = d.pos
  var nonAscii = false
  if first < 0 or first > d.input.len: reject(invalidSyntax, "invalid string start")
  let stop = scanRun(d.input, first, nonAscii)
  if stop >= d.input.len: reject(invalidSyntax, "unterminated string")
  let c = d.input[stop]
  if c < ' ': reject(invalidSyntax, "unescaped control character")
  var remaining = d.limits.maxStringBytes
  remaining.countBytes(stop - first)
  if nonAscii: checkUtf8(d.input.toOpenArray(first, stop - 1))
  if c == '"':
    d.pos = stop + 1
    return TextRun(plain: true, first: first)
  if keep and stop > first: decoded.add d.input.toOpenArray(first, stop - 1)
  d.pos = stop
  d.escaped(keep, decoded, remaining)
  result = TextRun(plain: false)

const KeyStackSize* = 512

func maxNameLen*(names: openArray[string]): int {.inline.} =
  result = 0
  for i in 0 ..< names.len:
    if names[i].len > result: result = names[i].len

func putByte(buf: var array[KeyStackSize, char]; used: var int; b: char) {.inline.} =
  let i = used
  if i >= 0 and i < buf.len:
    buf[i] = b
    used = i + 1

func appendUtf8(buf: var array[KeyStackSize, char]; used: var int; rune: Rune) {.inline.} =
  let code = ord(rune)
  if code <= 0x7f:
    putByte(buf, used, char(code))
  elif code <= 0x7ff:
    putByte(buf, used, char(0xc0 or (code shr 6)))
    putByte(buf, used, char(0x80 or (code and 0x3f)))
  elif code <= 0xffff:
    putByte(buf, used, char(0xe0 or (code shr 12)))
    putByte(buf, used, char(0x80 or ((code shr 6) and 0x3f)))
    putByte(buf, used, char(0x80 or (code and 0x3f)))
  else:
    putByte(buf, used, char(0xf0 or (code shr 18)))
    putByte(buf, used, char(0x80 or ((code shr 12) and 0x3f)))
    putByte(buf, used, char(0x80 or ((code shr 6) and 0x3f)))
    putByte(buf, used, char(0x80 or (code and 0x3f)))

func escapedKey(d: var ViewReader; keyBuf: var array[KeyStackSize, char]; keyLen: var int;
    overflow: var bool; overflowToken: var string; keepOverflow: var bool;
    names: openArray[string]; canSkip: bool; remaining: var int) {.raises: SerdeFailure.} =
  var high = false
  var start = d.pos
  template spill() =
    if not overflow:
      overflow = true
      keepOverflow = not canSkip or maxNameLen(names) > keyBuf.len
      if keepOverflow and keyLen > 0:
        overflowToken.add keyBuf.toOpenArray(0, keyLen - 1)
  template emitByte(b: char) =
    if not overflow and keyLen >= 0 and keyLen < keyBuf.len:
      keyBuf[keyLen] = b
      inc keyLen
    else:
      spill()
      if keepOverflow: overflowToken.add b
  while d.pos >= 0 and d.pos < d.input.len:
    var c = d.input[d.pos]
    inc d.pos
    if c == '\\' or c == '"':
      remaining.countBytes(d.pos - start - 1)
      if high:
        checkUtf8(d.input.toOpenArray(start, d.pos - 2))
        high = false
      if c == '"': return
      if d.pos < 0 or d.pos >= d.input.len: reject(invalidSyntax, "truncated escape")
      let code = d.input[d.pos]
      inc d.pos
      if code == 'u':
        let rune = d.unicodeEscape()
        let n = size(rune)
        remaining.countBytes(n)
        if not overflow and keyLen >= 0 and keyLen + n <= keyBuf.len:
          appendUtf8(keyBuf, keyLen, rune)
        else:
          spill()
          if keepOverflow: overflowToken.add rune
        start = d.pos
        continue
      c = unescape(code)
      if c == '\0': reject(invalidSyntax, "invalid escape")
      remaining.countBytes(1)
      start = d.pos
    elif c < ' ': reject(invalidSyntax, "unescaped control character")
    elif c >= '\x80': high = true
    emitByte(c)
  reject(invalidSyntax, "unterminated string")

func copySlice(dest: var array[KeyStackSize, char]; src: openArray[char]; first, count: int) {.inline.} =
  for i in 0 ..< count:
    let idx = first + i
    if i < dest.len and idx >= 0 and idx < src.len:
      dest[i] = src[idx]

func finishEscapedPrefix(d: var ViewReader; first, stop: int; keyBuf: var array[KeyStackSize, char];
    keyLen: var int; overflow: var bool; overflowToken: var string; keepOverflow: var bool;
    names: openArray[string]; canSkip: bool; remaining: var int) {.raises: SerdeFailure.} =
  let prefixLen = stop - first
  if prefixLen >= 0 and prefixLen <= keyBuf.len:
    copySlice(keyBuf, d.input, first, prefixLen)
    keyLen = prefixLen
  else:
    overflow = true
    keepOverflow = not canSkip or maxNameLen(names) > keyBuf.len
    if keepOverflow and prefixLen > 0: overflowToken.add d.input.toOpenArray(first, stop - 1)
  d.pos = stop
  d.escapedKey(keyBuf, keyLen, overflow, overflowToken, keepOverflow, names, canSkip, remaining)

func skipText(d: var ViewReader): TextRun {.raises: SerdeFailure.} =
  var unused = ""
  result = d.scanText(false, unused)

func plain(d: var ViewReader): TextSpan {.raises: SerdeFailure.} =
  let run = d.skipText()
  if not run.plain: reject(unsupportedValue, "escaped text requires a copy")
  result = span(d.input, run.first, d.pos - run.first - 1)

proc applyChars*[R](d: var ViewReader;
    consume: proc (text: openArray[char]): R {.raises: SerdeFailure.}): R {.raises: SerdeFailure.} =
  var token = ""
  let run = d.scanText(true, token)
  if not run.plain: result = consume(token)
  else: result = consume(d.input.toOpenArray(run.first, d.pos - 2))

func readTextSpan*(d: var ViewReader): TextSpan {.raises: SerdeFailure.} =
  if d.mode != readSpans: reject(unsupportedValue, "TextSpan requires fromJsonBorrowed")
  result = d.plain()

func readString*(d: var ViewReader): string {.raises: SerdeFailure.} =
  result = ""
  let run = d.scanText(true, result)
  if run.plain: result.add d.input.toOpenArray(run.first, d.pos - 2)

proc readTextView[D: Deserializer](d: var D): TextView {.raises: SerdeFailure.} =
  textView(d.readString())

func readTextView*(d: var ViewReader): TextView {.raises: SerdeFailure.} =
  if d.mode == readViews:
    var token = ""
    let run = d.scanText(d.copyEscapes, token)
    if run.plain:
      return TextView(shared: true, text: d.backing, first: run.first, count: d.pos - run.first - 1)
    if not d.copyEscapes: reject(unsupportedValue, "escaped text requires a copy")
    return textView(move(token))
  result = textView(d.readString())

proc deserialize*[D: Deserializer](d: var D; t: typedesc[TextView]): TextView {.raises: SerdeFailure.} =
  result = d.readTextView()

func readBool*(d: var ViewReader): bool {.raises: SerdeFailure.} =
  let c = d.peek()
  case c
  of 't': d.bareKeyword("true"); result = true
  of 'f': d.bareKeyword("false"); result = false
  else: d.unexpectedValue(c, "expected boolean")

func readPresence*(d: var ViewReader): bool {.raises: SerdeFailure.} =
  result = d.peek() != 'n'
  if not result: d.bareKeyword("null")

include numbers

func finishRead*(d: var ViewReader) {.raises: SerdeFailure.} =
  if d.peek() != '\0': reject(trailingData, "expected end of input")

func skipKey(d: var ViewReader) {.raises: SerdeFailure.} = discard d.skipText()
func skipScalar(d: var ViewReader) {.raises: SerdeFailure.} =
  if d.peek() == '"': discard d.skipText()
  else: d.skipBareScalar()

type Reader = ViewReader
include framing

# Retain a baseline for adapter conformance and allocation benchmarks.
when not defined(sersirJsonOwnedKeys):
  # Cold path for escaped keys: kept out of line so the 512-byte stack buffer
  # and maxNameLen check never affect the plain unescaped key fast path.
  proc readEscapedKey(d: var ViewReader; keyStart, first, stop: int; remaining: var int;
      names: openArray[string]; plan: openArray[KeyPlanEntry];
      canSkip: bool; dest: out MatchedField) {.noinline, raises: SerdeFailure.} =
    var keyBuf = default(array[KeyStackSize, char])
    var keyLen = 0
    var overflow = false
    var keepOverflow = false
    var overflowToken = ""
    d.finishEscapedPrefix(first, stop, keyBuf, keyLen, overflow, overflowToken, keepOverflow,
      names, canSkip, remaining)
    let keyEnd = d.pos - 1
    d.expect(':')
    var hit = SpellingHint(found: false)
    if not overflow:
      hit = matchKey(keyBuf.toOpenArray(0, keyLen - 1), names, plan)
    elif keepOverflow:
      hit = matchKey(overflowToken, names, plan)
    if hit.found:
      dest = MatchHit(spelling: hit.id)
      return
    if canSkip:
      atPath(parseStringToken(d.input.toOpenArray(keyStart, keyEnd), d.limits)):
        d.skipValue()
      dest = MatchSkipped()
      return
    let unknown =
      if overflow: move(overflowToken)
      else: ownedKey(keyBuf.toOpenArray(0, keyLen - 1))
    dest = MatchUnknown(name: ensureMove(unknown))

  # Decode only on a prediction miss. Fill the caller's result in place:
  # MatchUnknown may own a string, whereas the common MatchHit never needs one.
  proc readUnpredictedKey(d: var ViewReader; names: openArray[string]; plan: openArray[KeyPlanEntry];
      canSkip: bool; dest: out MatchedField) {.raises: SerdeFailure.} =
    if names.len == 0 and canSkip:
      let c = d.peek()
      if c != '"': d.unexpectedValue(c, "expected \"")
      let start = d.pos
      let run = d.skipText()
      let keyEnd = d.pos - 1
      d.expect(':')
      atPath(if run.plain: ownedKey(d.input.toOpenArray(run.first, keyEnd - 1))
        else: parseStringToken(d.input.toOpenArray(start, keyEnd), d.limits)):
        d.skipValue()
      dest = MatchSkipped()
      return
    let c0 = d.peek()
    if c0 != '"': d.unexpectedValue(c0, "expected \"")
    let keyStart = d.pos
    inc d.pos
    let first = d.pos
    var nonAscii = false
    if first < 0 or first > d.input.len: reject(invalidSyntax, "invalid string start")
    let stop = scanRun(d.input, first, nonAscii)
    if stop >= d.input.len: reject(invalidSyntax, "unterminated string")
    let c = d.input[stop]
    if c < ' ': reject(invalidSyntax, "unescaped control character")
    var remaining = d.limits.maxStringBytes
    remaining.countBytes(stop - first)
    if nonAscii: checkUtf8(d.input.toOpenArray(first, stop - 1))
    if c == '"':
      d.pos = stop + 1
      let last = stop - 1
      d.expect(':')
      let hit = matchKey(d.input.toOpenArray(first, last), names, plan)
      if hit.found:
        dest = MatchHit(spelling: hit.id)
        return
      if canSkip:
        # atPath evaluates its name only if skipValue raises. The input is
        # immutable, so the slice is still available after any nested skip.
        atPath(ownedKey(d.input.toOpenArray(first, last))):
          d.skipValue()
        dest = MatchSkipped()
        return
      dest = MatchUnknown(name: ownedKey(d.input.toOpenArray(first, last)))
      return
    d.readEscapedKey(keyStart, first, stop, remaining, names, plan, canSkip, dest)

  proc nextMatchedField*(d: var ViewReader; index: RecordPosition; names: openArray[string]; expected: SpellingHint;
      plan: openArray[KeyPlanEntry]; canSkip: bool): MatchedField {.inline, raises: SerdeFailure.} =
    if not d.more(int(index), '}'): return MatchEnd()
    if expectedKey(d.input, d.pos, d.limits.maxStringBytes, names, expected):
      return MatchHit(spelling: expected.id)
    d.readUnpredictedKey(names, plan, canSkip, result)

func checkInput(input: openArray[char]; limits: DecodeLimits) {.raises: SerdeFailure.} =
  limits.checkLimits()
  if input.len > limits.maxInputBytes: reject(outOfRange, "input byte limit exceeded")

func tokenReader(input: openArray[char]; limits: DecodeLimits): ViewReader {.inline.} =
  ViewReader(input: input, limits: limits, mode: readOwned)

func parseStringTokenInto*(input: openArray[char]; limits: DecodeLimits;
    keyBuf: var array[KeyStackSize, char]; keyLen: var int; overflow: var bool;
    overflowToken: var string; keepOverflow: var bool;
    names: openArray[string]; canSkip: bool) {.raises: SerdeFailure.} =
  ## Decode one isolated escaped string token into a caller stack buffer when it fits.
  var d = tokenReader(input, limits)
  let c0 = d.peek()
  if c0 != '"': d.unexpectedValue(c0, "expected \"")
  inc d.pos
  let first = d.pos
  var nonAscii = false
  if first < 0 or first > d.input.len: reject(invalidSyntax, "invalid string start")
  let stop = scanRun(d.input, first, nonAscii)
  if stop >= d.input.len: reject(invalidSyntax, "unterminated string")
  let c = d.input[stop]
  if c < ' ': reject(invalidSyntax, "unescaped control character")
  var remaining = d.limits.maxStringBytes
  let prefixLen = stop - first
  remaining.countBytes(prefixLen)
  if nonAscii: checkUtf8(d.input.toOpenArray(first, stop - 1))
  if c == '"':
    d.pos = stop + 1
    if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")
    if prefixLen >= 0 and prefixLen <= keyBuf.len:
      copySlice(keyBuf, input, first, prefixLen)
      keyLen = prefixLen
    else:
      overflow = true
      keepOverflow = not canSkip or maxNameLen(names) > keyBuf.len
      if keepOverflow and prefixLen > 0: overflowToken.add input.toOpenArray(first, stop - 1)
    return
  d.finishEscapedPrefix(first, stop, keyBuf, keyLen, overflow, overflowToken, keepOverflow,
    names, canSkip, remaining)
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func parseStringToken*(input: openArray[char]; limits: DecodeLimits): string {.raises: SerdeFailure.} =
  ## Decode one isolated string token without checking document trailing data.
  var d = tokenReader(input, limits)
  result = d.readString()
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func parseBoolToken*(input: openArray[char]; limits: DecodeLimits): bool {.raises: SerdeFailure.} =
  ## Decode one isolated boolean token without checking document trailing data.
  var d = tokenReader(input, limits)
  result = d.readBool()
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func parseIntToken*(input: openArray[char]; limits: DecodeLimits): int64 {.raises: SerdeFailure.} =
  ## Decode one isolated signed integer token without checking document trailing data.
  var d = tokenReader(input, limits)
  result = d.readInt()
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func parseUIntToken*(input: openArray[char]; limits: DecodeLimits): uint64 {.raises: SerdeFailure.} =
  ## Decode one isolated unsigned integer token without checking document trailing data.
  var d = tokenReader(input, limits)
  result = d.readUInt()
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func parseFloatToken*[F: SomeFloat](input: openArray[char]; t: typedesc[F];
    limits: DecodeLimits): F {.raises: SerdeFailure.} =
  ## Decode one isolated float token without checking document trailing data.
  var d = tokenReader(input, limits)
  result = d.readFloat(F)
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

func validateScalarToken*(input: openArray[char]; limits = DefaultDecodeLimits) {.raises: SerdeFailure.} =
  ## Validate one isolated scalar token, including arbitrary-precision numbers in skipped fields.
  var d = tokenReader(input, limits)
  d.skipScalar()
  if d.pos != input.len: reject(invalidSyntax, "unexpected character after token")

proc fromJson*[T: Deserializable[ViewReader]](input: openArray[char]; t: typedesc[T];
    limits = DefaultDecodeLimits): T {.raises: SerdeFailure.} =
  ## Read owned values. Do not retain input or accept span requests.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, mode: readOwned)
  let value = deserialize(d, T)
  d.finishRead()
  result = ensureMove(value)

proc fromJsonView*[T: Deserializable[ViewReader]](input: sink string; t: typedesc[T];
    copyEscapes = true; limits = DefaultDecodeLimits): T {.raises: SerdeFailure.} =
  ## Share unescaped TextView payloads. Escapes need decoding into separate
  ## storage; pass copyEscapes = false to reject such payloads instead.
  checkInput(input, limits)
  let backing = input
  var d = ViewReader(input: input, limits: limits, mode: readViews, backing: backing, copyEscapes: copyEscapes)
  let value = deserialize(d, T)
  d.finishRead()
  result = ensureMove(value)

# Select the library constructor before introducing the model's overloads.
type Wrap[T] = proc(input: openArray[char]; value: sink T): Borrowed[T, char] {.nimcall.}
func document[T](): Wrap[T] {.inline.} = sersir.borrowed[char, T]

proc fromJsonBorrowed*[T: Deserializable[ViewReader]](input: openArray[char]; t: typedesc[T];
    limits = DefaultDecodeLimits): Borrowed[T,
    char] {.raises: SerdeFailure.} =
  ## One input borrow. Resolve `TextSpan` fields with `doc[part]`.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, mode: readSpans)
  let value = deserialize(d, T)
  d.finishRead()
  result = document[T]()(input, ensureMove(value))

proc borrowJsonString*(input: openArray[char]; limits = DefaultDecodeLimits): openArray[char] {.readonlyView,
    raises: SerdeFailure.} =
  ## Exactly one plain JSON string.
  checkInput(input, limits)
  var d = ViewReader(input: input, limits: limits, mode: readSpans)
  let part = d.plain()
  d.finishRead()
  result = input.slice(part)
