## Implementation of the blocking stream API. Import sersir_json/io.
{.feature: "staticContracts".}
import std/streams
import sersir
import sersir_json/[views, writer, text]
include boundary

const chunk = 4096

type
  Reader = object
    input: Stream
    buf, scratch: string
    limits: DecodeLimits
    pos, used, depth, remaining: int
    eof: bool
  Token = object
    plain: bool      # validated string with no escapes
    case spilled: bool
    of true: discard # scratch owns every fragment
    else: first: int # offset in the current refill
  Output = object
    stream: Stream
    buf: string = newStringOfCap(chunk)
    number: string = "" # Reused float formatting scratch.
    sent: int = 0

proc `=copy`(dest: var Output; src: Output) {.error.}
proc `=dup`(src: Output): Output {.error.}

proc `=copy`(dest: var Reader; src: Reader) {.error.}
proc `=dup`(src: Reader): Reader {.error.}

proc initReader(d: out Reader; input: Stream; limits: DecodeLimits) {.raises: SerdeFailure.} =
  limits.checkLimits()
  d = Reader(input: input, buf: newString(chunk), limits: limits, remaining: limits.maxInputBytes)
  if d.buf.isOom: reject(outOfRange, "cannot allocate stream buffer")

proc refill(d: var Reader) {.raises: SerdeFailure.} =
  if d.input.readDataStrImpl == nil and d.input.readDataImpl == nil:
    reject(ioFailure, "stream does not support reads")
  # At the exact limit, probe one byte to distinguish EOF from a longer message.
  let request = max(1, min(chunk, d.remaining))
  try:
    d.used = d.input.readDataStr(d.buf, 0 .. request - 1)
  except:
    if d.buf.isOom: reject(outOfRange, "cannot refill stream buffer")
    reject(ioFailure, "stream read failed")
  if d.used < 0 or d.used > request: reject(ioFailure, "invalid stream read length")
  if d.used > d.remaining: reject(outOfRange, "input byte limit exceeded")
  d.remaining -= d.used
  d.pos = 0
  if d.used == 0: d.eof = true

proc raw(d: var Reader): char {.inline, raises: SerdeFailure.} =
  if d.pos == d.used:
    if not d.eof: d.refill()
    if d.eof: return '\0'
  if d.pos < 0 or d.pos >= d.buf.len: reject(ioFailure, "invalid stream buffer")
  result = d.buf[d.pos]
  if result == '\0': reject(invalidSyntax, "raw NUL in JSON")

proc peek(d: var Reader): char {.inline, raises: SerdeFailure.} =
  while true:
    result = d.raw()
    if result notin {' ', '\t', '\r', '\n'}: break
    inc d.pos

proc expect(d: var Reader; c: char; kind = invalidSyntax) {.raises: SerdeFailure.} =
  if d.peek() != c: reject(kind, "expected " & $c)
  inc d.pos

func bytes(d {.byref.}: Reader; token: Token): openArray[char] {.readonlyView.} =
  if token.spilled: result = d.scratch.toOpenArray(0, d.scratch.len - 1)
  else: result = d.buf.toOpenArray(token.first, d.pos - 1)

proc bareToken(d: var Reader): Token {.raises: SerdeFailure.} =
  # Scan a bare scalar up to the first JSON token delimiter or EOF.
  # On a short read, spill whole spans into scratch; no slice survives a refill.
  var first = d.pos
  result = Token(spilled: false, first: first, plain: false)
  while true:
    block:
      let buf = d.buf.toOpenArray(0, d.used - 1)
      var done = false
      var i = d.pos
      while i >= 0 and i < buf.len:
        let c = buf[i]
        if c in TokenStops:
          done = true
          break
        if c == '\0': reject(invalidSyntax, "raw NUL in JSON")
        inc i
      d.pos = i
      if done and not result.spilled: break
      if not result.spilled:
        d.scratch.setLen(0)
        if d.scratch.isOom: reject(outOfRange, "cannot reset stream token")
        result = Token(spilled: true, plain: false)
      if i > first:
        d.scratch.add buf.toOpenArray(first, i - 1)
        if d.scratch.isOom: reject(outOfRange, "cannot grow stream token")
      if done: break
    d.refill()
    if d.eof: break
    first = 0

proc stringToken(d: var Reader): Token {.raises: SerdeFailure.} =
  # Scan a quoted string in place while it fits. On a short read, spill whole
  # spans and carry the escape state across refills. Caller verified d.peek() == '"'.
  var first = d.pos
  result = Token(spilled: false, first: first, plain: true)
  inc d.pos
  var escaped = false
  var nonAscii = false
  var closed = false
  while true:
    block:
      let buf = d.buf.toOpenArray(0, d.used - 1)
      var done = false
      var i = d.pos
      while i >= 0 and i < buf.len:
        if not escaped:
          var high = false
          i = scanRun(buf, i, high)
          nonAscii = nonAscii or high
          if i < 0 or i >= buf.len: break
        let c = buf[i]
        inc i
        if c < ' ' or (not escaped and c == '"'):
          done = true
          closed = c == '"'
          break
        if escaped:
          escaped = false
          # After an escape the decoder validates the whole token. Look for
          # nearby escapes before starting another scan of the buffer.
          let start = i
          while i >= 0 and i < buf.len and i - start < 8:
            let next = buf[i]
            if next < ' ' or next == '"': break
            inc i
            if next == '\\':
              escaped = true
              break
        else:
          result.plain = false
          escaped = true
      let prefix = if result.spilled: d.scratch.len else: 0
      let len = prefix + (i - first) - 1 - ord(done)
      if result.plain and len > d.limits.maxStringBytes:
        reject(outOfRange, "string byte limit exceeded")
      # At most six bytes per decoded byte, plus an unfinished surrogate
      # pair (up to 11 bytes). Beyond that, the prefix proves an error.
      if not done and len >= 12 and (len - 12) div 6 >= d.limits.maxStringBytes:
        done = true
      d.pos = i
      if done and not result.spilled: break
      if not result.spilled:
        d.scratch.setLen(0)
        if d.scratch.isOom: reject(outOfRange, "cannot reset stream token")
        result = Token(spilled: true, plain: result.plain)
      if i > first:
        d.scratch.add buf.toOpenArray(first, i - 1)
        if d.scratch.isOom: reject(outOfRange, "cannot grow stream token")
      if done: break
    d.refill()
    if d.eof: break
    first = 0
  if not closed:
    # Reuse the view reader's error order for malformed and truncated escapes.
    validateScalarToken(d.bytes(result), d.limits)
    reject(invalidSyntax, "unterminated string")
  if result.plain and nonAscii: checkUtf8(d.bytes(result))

proc skipBareScalar(d: var Reader) {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'t', 'f', 'n', '-', '0'..'9'}:
    if c == '\0': reject(invalidSyntax, "unexpected end of input")
    reject(invalidSyntax, "expected a JSON value")
  let tok = d.bareToken()
  validateScalarToken(d.bytes(tok), d.limits)

proc unexpectedValue(d: var Reader; c: char; expected: string) {.noreturn, raises: SerdeFailure.} =
  case c
  of '"', '[', '{': reject(wrongType, expected)
  of 't', 'f', 'n', '-', '0'..'9':
    d.skipBareScalar()
    reject(wrongType, expected)
  else:
    if c == '\0': reject(invalidSyntax, "unexpected end of input")
    reject(invalidSyntax, "expected a JSON value")

proc applyChars*[R](d: var Reader;
    consume: proc (text: openArray[char]): R {.raises: SerdeFailure.}): R {.raises: SerdeFailure.} =
  let c = d.peek()
  if c != '"': d.unexpectedValue(c, "expected \"")
  let tok = d.stringToken()
  let input = d.bytes(tok)
  if tok.plain: return consume(input.toOpenArray(1, input.len - 2))
  let decoded = parseStringToken(input, d.limits)
  result = consume(decoded)

proc readString*(d: var Reader): string {.raises: SerdeFailure.} =
  let c = d.peek()
  if c != '"': d.unexpectedValue(c, "expected \"")
  let tok = d.stringToken()
  let input = d.bytes(tok)
  if not tok.plain: return parseStringToken(input, d.limits)
  result = ""
  result.add input.toOpenArray(1, input.len - 2)
  if result.isOom: reject(outOfRange, "cannot allocate JSON string")

proc readBool*(d: var Reader): bool {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'t', 'f'}: d.unexpectedValue(c, "expected boolean")
  let tok = d.bareToken()
  result = parseBoolToken(d.bytes(tok), d.limits)
proc readInt*(d: var Reader): int64 {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: d.unexpectedValue(c, "expected integer")
  let tok = d.bareToken()
  result = parseIntToken(d.bytes(tok), d.limits)
proc readUInt*(d: var Reader): uint64 {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: d.unexpectedValue(c, "expected integer")
  let tok = d.bareToken()
  result = parseUIntToken(d.bytes(tok), d.limits)
proc readFloat*[F: SomeFloat](d: var Reader; t: typedesc[F]): F {.raises: SerdeFailure.} =
  let c = d.peek()
  if c notin {'-', '0'..'9'}: d.unexpectedValue(c, "expected number")
  let tok = d.bareToken()
  result = parseFloatToken(d.bytes(tok), F, d.limits)
proc readPresence*(d: var Reader): bool {.raises: SerdeFailure.} =
  result = d.peek() != 'n'
  if not result:
    let tok = d.bareToken()
    let word = d.bytes(tok)
    if word != "null".toOpenArray(): reject(invalidSyntax, "expected null")
proc skipScalar(d: var Reader) {.raises: SerdeFailure.} =
  if d.peek() == '"':
    let tok = d.stringToken()
    if not tok.plain: validateScalarToken(d.bytes(tok), d.limits)
  else: d.skipBareScalar()
proc skipKey(d: var Reader) {.raises: SerdeFailure.} =
  let c = d.peek()
  if c != '"': d.unexpectedValue(c, "expected \"")
  let tok = d.stringToken()
  if not tok.plain: validateScalarToken(d.bytes(tok), d.limits)
proc finishRead*(d: var Reader) {.raises: SerdeFailure.} =
  if d.peek() != '\0': reject(trailingData, "expected end of input")

include framing

when not defined(sersirJsonOwnedKeys):
  proc readEscapedField(d: var Reader; tok: Token; names: openArray[string];
      plan: openArray[KeyPlanEntry]; canSkip: bool; dest: out MatchedField) {.noinline, raises: SerdeFailure.} =
    var hit = SpellingHint(found: false)
    var keyBuf = default(array[KeyStackSize, char])
    var keyLen = 0
    var overflow = false
    var keepOverflow = false
    var decoded = ""
    block:
      let input = d.bytes(tok)
      parseStringTokenInto(input, d.limits, keyBuf, keyLen, overflow, decoded, keepOverflow, names, canSkip)
      if not overflow:
        hit = matchKey(keyBuf.toOpenArray(0, keyLen - 1), names, plan)
      elif keepOverflow:
        hit = matchKey(decoded, names, plan)
    if hit.found:
      d.expect(':')
      dest = MatchHit(spelling: hit.id)
      return
    let owner = if tok.spilled: d.scratch else: d.buf
    let first = if tok.spilled: 0 else: tok.first
    let last = if tok.spilled: owner.len - 1 else: d.pos - 1
    d.expect(':')
    if canSkip:
      atPath(parseStringToken(owner.toOpenArray(first, last), d.limits)):
        d.skipValue()
      dest = MatchSkipped()
      return
    let unknown =
      if overflow: move(decoded)
      else: ownedKey(keyBuf.toOpenArray(0, keyLen - 1))
    dest = MatchUnknown(name: ensureMove(unknown))

  proc nextMatchedField*(d: var Reader; index: RecordPosition; names: openArray[string]; expected: SpellingHint;
      plan: openArray[KeyPlanEntry]; canSkip: bool): MatchedField {.raises: SerdeFailure.} =
    if not d.more(int(index), '}'): return MatchEnd()
    if names.len == 0 and canSkip:
      let c = d.peek()
      if c != '"': d.unexpectedValue(c, "expected \"")
      let tok = d.stringToken()
      if not tok.plain: validateScalarToken(d.bytes(tok), d.limits)
      let owner = if tok.spilled: d.scratch else: d.buf
      let first = if tok.spilled: 0 else: tok.first
      let last = if tok.spilled: owner.len - 1 else: d.pos - 1
      d.expect(':')
      atPath(if tok.plain: ownedKey(owner.toOpenArray(first + 1, last - 1))
        else: parseStringToken(owner.toOpenArray(first, last), d.limits)):
        d.skipValue()
      return MatchSkipped()
    if expectedKey(d.buf.toOpenArray(0, d.used - 1), d.pos, d.limits.maxStringBytes, names, expected):
      return MatchHit(spelling: expected.id)
    let c = d.peek()
    if c != '"': d.unexpectedValue(c, "expected \"")
    let tok = d.stringToken()
    if tok.plain:
      var hit = SpellingHint(found: false)
      block:
        let input = d.bytes(tok)
        hit = matchKey(input.toOpenArray(1, input.len - 2), names, plan)
      if hit.found:
        d.expect(':')
        return MatchHit(spelling: hit.id)
      # Retain a COW owner, never a slice across a possible refill. For a
      # successful skip within one block this creates no string allocation.
      let owner = if tok.spilled: d.scratch else: d.buf
      let first = if tok.spilled: 1 else: tok.first + 1
      let last = if tok.spilled: owner.len - 2 else: d.pos - 2
      d.expect(':')
      if canSkip:
        atPath(ownedKey(owner.toOpenArray(first, last))): d.skipValue()
        return MatchSkipped()
      return MatchUnknown(name: ownedKey(owner.toOpenArray(first, last)))
    d.readEscapedField(tok, names, plan, canSkip, result)

proc readJson*[T: Deserializable[Reader]](input: Stream; t: typedesc[T];
    limits = DefaultDecodeLimits): T {.raises: SerdeFailure.} =
  ## Read through EOF. No TextSpan or references into the refill buffer.
  var d: Reader
  initReader(d, input, limits)
  result = d.readDocument(T)

proc readJsonArray*[T: Deserializable[Reader]; C](input: Stream; t: typedesc[T]; state: var C;
    consume: proc (state: var C; item: sink T) {.raises: SerdeFailure.};
    limits = DefaultDecodeLimits): int {.raises: SerdeFailure.} =
  ## Deliver items synchronously. An error does not roll back earlier items.
  var d: Reader
  initReader(d, input, limits)
  var n = 0
  let count = d.openSeq()
  while d.nextElement(ElementPosition(n), count):
    atPath($n):
      # Unread bytes include the current chunk when a token spans refills.
      let before = d.remaining + d.used - d.pos
      let item = deserialize(d, T)
      if d.depth != 1 or d.remaining + d.used - d.pos == before:
        reject(invalidSyntax, "expected a complete array item")
      (block: consume)(state, ensureMove(item))
    inc n
  d.closeSeq()
  d.finishRead()
  result = n

func checkBuffer(b: Output) {.raises: SerdeFailure.} =
  # A failed reservation can return a non-empty sentinel. Never expose it
  # as a prefix, or invoke a serializer/producer before checking it.
  if b.buf.isOom: reject(outOfRange, "cannot allocate stream buffer")

proc drain(b: var Output) {.raises: SerdeFailure.} =
  if b.buf.len == 0: return
  if b.stream.writeDataImpl == nil: reject(ioFailure, "stream does not support writes")
  # Stream.write(string) may allocate a NUL-terminated copy. On failure it
  # can pass a sentinel with the original length. Use only the live bytes;
  # writeData consumes them synchronously, before the buffer is reused.
  try: b.stream.writeData(readRawData(b.buf), b.buf.len)
  except: reject(ioFailure, "stream write failed")
  b.sent += b.buf.len
  b.buf.setLen(0)

proc add*(b: var Output; c: char) {.inline, raises: SerdeFailure.} =
  let before = b.buf.len
  b.buf.add c
  if b.buf.isOom or b.buf.len != before + 1: reject(outOfRange, "cannot grow stream buffer")
  if b.buf.len == chunk: b.drain()

proc appendBlock(b: var Output; text: openArray[char]) {.inline, raises: SerdeFailure.} =
  let expected = b.buf.len + text.len
  b.buf.add text
  if b.buf.isOom or b.buf.len != expected: reject(outOfRange, "cannot grow stream buffer")
  if b.buf.len == chunk: b.drain()

proc add*(b: var Output; text: openArray[char]) {.raises: SerdeFailure.} =
  if text.len <= chunk - b.buf.len:
    b.appendBlock(text)
    return
  var first = 0
  while first < text.len:
    let last = min(text.len - first, chunk - b.buf.len) + first
    b.appendBlock(text.toOpenArray(first, last - 1))
    first = last

proc addInt*[I: int64|uint64](b: var Output; n: I) {.raises: SerdeFailure.} =
  var buf = default(NumBuffer)
  when I is int64: b.add(buf.formatInto(int64(n)))
  else: b.add(buf.formatInto(uint64(n)))
proc addFloat*[F: SomeFloat](b: var Output; n: F) {.raises: SerdeFailure.} =
  b.number.setLen(0)
  when F is float32: b.number.addFloat float32(n)
  else: b.number.addFloat float64(n)
  if b.number.isOom: reject(outOfRange, "cannot format JSON number")
  # Snapshot the COW string before taking a mutable reference to b.
  let digits = b.number
  b.add(digits)

proc finishWrite*(s: var JsonWriter[Output]): int {.raises: SerdeFailure.} =
  s.finishValue()
  s.buf.drain()
  result = s.buf.sent

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; value: T): int {.raises: SerdeFailure.} =
  ## Byte count on success. A failing write may leave a prefix in the stream.
  var s = writer(Output(stream: output))
  s.buf.checkBuffer()
  serialize(s, value)
  result = s.finishWrite()

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; doc: Borrowed[T,
    char]): int {.raises: SerdeFailure.} =
  var s = writer(doc.source, Output(stream: output))
  s.buf.checkBuffer()
  serialize(s, doc.value)
  result = s.finishWrite()

proc writeJsonArray*[T: Serializable[JsonWriter[Output]]; C](output: Stream; count: int; state: var C;
    produce: proc (state: var C): T {.raises: SerdeFailure.}): int {.raises: SerdeFailure.} =
  ## Stream a known number of items. No seq[T] or whole-document buffer.
  var s = writer(Output(stream: output))
  s.buf.checkBuffer()
  if count < 0: reject(invalidValue, "negative item count")
  s.beginSeq(count)
  for i in 0 ..< count:
    atPath($i):
      s.writeElement(ElementPosition(i))
      serialize(s, (block: produce)(state))
  s.endSeq()
  result = s.finishWrite()
