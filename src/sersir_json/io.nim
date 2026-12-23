## Buffered blocking streams. Callers own, flush and close their streams.
import std/streams
import sersir
export serialize, deserialize, diagnostic, SerdeError, SerdeFailure, DecodeLimits, DefaultDecodeLimits
import sersir/series
import sersir_json/[views, writer]
include boundary

type
  Reader = object
    input: Stream
    buf, scratch: string
    limits: DecodeLimits
    pos, used, depth, remaining: int
    eof: bool
  Output = object
    stream: Stream
    text: string = ""
    sent: int = 0

const chunk = 4096

proc initReader(d: out Reader; input: Stream; limits: DecodeLimits) {.raises: SerdeFailure.} =
  limits.checkLimits()
  d = Reader(input: input, buf: newString(chunk), limits: limits, remaining: limits.maxInputBytes)

proc raw(d: var Reader): char {.raises: SerdeFailure.} =
  if d.pos == d.used:
    if d.eof: return '\0'
    if d.input.readDataStrImpl == nil and d.input.readDataImpl == nil:
      reject(ioFailure, "stream does not support reads")
    # At the exact limit, probe one byte to distinguish EOF from a longer message.
    let request = max(1, min(chunk, d.remaining))
    try:
      d.used = d.input.readDataStr(d.buf, 0 .. request - 1)
    except: reject(ioFailure, "stream read failed")
    if d.used < 0 or d.used > request: reject(ioFailure, "invalid stream read length")
    if d.used > d.remaining: reject(outOfRange, "input byte limit exceeded")
    d.remaining -= d.used
    d.pos = 0
    if d.used == 0:
      d.eof = true
      return '\0'
  result = d.buf[d.pos]
  if result == '\0': reject(invalidSyntax, "raw NUL in JSON")

proc peek(d: var Reader): char {.raises: SerdeFailure.} =
  while true:
    result = d.raw()
    if result notin {' ', '\t', '\r', '\n'}: break
    inc d.pos

proc expect(d: var Reader; c: char; kind = invalidSyntax) {.raises: SerdeFailure.} =
  if d.peek() != c: reject(kind, "expected " & $c)
  inc d.pos

proc token(d: var Reader) {.raises: SerdeFailure.} =
  # Only find scalar boundaries here. The in-memory scanner validates syntax,
  # numeric ranges, Unicode and escapes, including across chunk boundaries.
  d.scratch.setLen(0)
  if d.peek() == '"':
    inc d.pos
    d.scratch.add '"'
    var escaped = false
    while true:
      let c = d.raw()
      if c == '\0': reject(invalidSyntax, "unterminated string")
      # At most six source bytes per decoded byte. scanText checks the exact size.
      if (escaped or c != '"') and (d.scratch.len - 1) div 6 >= d.limits.maxStringBytes:
        reject(outOfRange, "string byte limit exceeded")
      d.scratch.add c
      inc d.pos
      if escaped: escaped = false
      elif c == '"': break
      elif c == '\\': escaped = true
  else:
    while true:
      let c = d.raw()
      if c in {'\0', ' ', '\t', '\r', '\n', ',', ':', '[', ']', '{', '}', '"'}: break
      d.scratch.add c
      inc d.pos
    if d.scratch.len == 0: reject(wrongType, "expected scalar")

proc scalar[T](d: var Reader; t: typedesc[T]): T {.untyped, raises: SerdeFailure.} =
  d.token()
  result = fromJson(d.scratch, T, d.limits)

proc applyChars*[R](d: var Reader;
    consume: proc (text: openArray[char]): R {.raises: SerdeFailure.}): R {.raises: SerdeFailure.} =
  # A plain token shares scratch only during the callback. Escapes need decoded storage.
  d.token()
  let view = fromJsonView(d.scratch, TextView, limits = d.limits)
  result = consume(view.chars)

proc readBool*(d: var Reader): bool {.raises: SerdeFailure.} = d.scalar(bool)
proc readString*(d: var Reader): string {.raises: SerdeFailure.} = d.scalar(string)
proc readInt*(d: var Reader): int64 {.raises: SerdeFailure.} = d.scalar(int64)
proc readUInt*(d: var Reader): uint64 {.raises: SerdeFailure.} = d.scalar(uint64)
proc readFloat*[F: SomeFloat](d: var Reader; t: typedesc[F]): F {.untyped, raises: SerdeFailure.} = d.scalar(F)
proc readPresence*(d: var Reader): bool {.raises: SerdeFailure.} =
  result = d.peek() != 'n'
  if not result:
    d.token()
    if d.scratch != "null": reject(invalidSyntax, "expected null")
proc skipScalar(d: var Reader) {.raises: SerdeFailure.} =
  d.token()
  validateScalar(d.scratch, d.limits)
proc skipKey(d: var Reader) {.raises: SerdeFailure.} =
  if d.peek() != '"': reject(wrongType, "expected string key")
  d.skipScalar()
proc finishRead*(d: var Reader) {.raises: SerdeFailure.} =
  if d.peek() != '\0': reject(trailingData, "expected end of input")

include framing

proc readJson*[T: Deserializable[Reader]](input: Stream; t: typedesc[T];
    limits = DefaultDecodeLimits): T {.untyped, raises: SerdeFailure.} =
  ## Read through EOF. No TextSpan or references into the refill buffer.
  var d: Reader
  initReader(d, input, limits)
  result = closed(decode[Reader, T])(d, T)

proc readJsonArray*[T: Deserializable[Reader]; C](input: Stream; t: typedesc[T]; state: var C;
    consume: proc (state: var C; item: sink T) {.raises: SerdeFailure.};
    limits = DefaultDecodeLimits): int {.untyped, raises: SerdeFailure.} =
  ## Deliver items synchronously. An error does not roll back earlier items.
  var d: Reader
  initReader(d, input, limits)
  let n = closed(readSeries[Reader, T, C])(d, T, state, consume)
  d.finishRead()
  result = n

proc drain(b: var Output) {.raises: SerdeFailure.} =
  if b.text.len == 0: return
  if b.stream.writeDataImpl == nil: reject(ioFailure, "stream does not support writes")
  try: b.stream.write(b.text)
  except: reject(ioFailure, "stream write failed")
  b.sent += b.text.len
  b.text.setLen(0)

proc add*(b: var Output; c: char) {.raises: SerdeFailure.} =
  b.text.add c
  if b.text.len >= chunk: b.drain()
proc add*(b: var Output; text: openArray[char]) {.raises: SerdeFailure.} =
  var first = 0
  while first < text.len:
    let count = min(chunk - b.text.len, text.len - first)
    b.text.add text.toOpenArray(first, first + count - 1)
    first += count
    if b.text.len >= chunk: b.drain()
proc addInt*[I: int64|uint64](b: var Output; n: I) {.untyped, raises: SerdeFailure.} =
  b.text.addInt n
  if b.text.len >= chunk: b.drain()
proc addFloat*[F: SomeFloat](b: var Output; n: F) {.untyped, raises: SerdeFailure.} =
  b.text.addFloat n
  if b.text.len >= chunk: b.drain()

proc finishWrite*(s: var JsonWriter[Output]): int {.raises: SerdeFailure.} =
  s.buf.drain()
  result = s.buf.sent

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; value: T): int {.untyped, raises: SerdeFailure.} =
  ## Byte count on success. A failing write may leave a prefix in the stream.
  var s = writer(Output(stream: output))
  result = closed(encode[int, JsonWriter[Output], T])(s, value)

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; doc: Borrowed[T, char]): int {.untyped,
    raises: SerdeFailure.} =
  var s = writer(doc.source, Output(stream: output))
  result = closed(encode[int, JsonWriter[Output], T])(s, doc.value)

proc writeJsonArray*[T: Serializable[JsonWriter[Output]]; C](output: Stream; count: int; state: var C;
    produce: proc (state: var C): T {.raises: SerdeFailure.}): int {.untyped, raises: SerdeFailure.} =
  ## Stream a known number of items. No seq[T] or whole-document buffer.
  var s = writer(Output(stream: output))
  closed(writeSeries[JsonWriter[Output], T, C])(s, count, state, produce)
  result = s.finishWrite()
