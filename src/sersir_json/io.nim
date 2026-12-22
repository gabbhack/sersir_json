## Buffered blocking streams. Callers own, flush and close their streams.
import std/[streams, result]
import sersir
export serialize, deserialize, Result, Ok, Err, SerdeError, SerdeFailure
import sersir/series
import sersir_json/[views, writer]

type
  Reader = object
    input: Stream
    buf: string
    pos, used: int
    eof: bool
  Output = object
    stream: Stream
    text: string = ""
    sent: int = 0

const chunk = 4096

proc initReader(d: out Reader; input: Stream) =
  d = Reader(input: input, buf: newString(chunk))

proc raw(d: var Reader): char {.raises: SerdeFailure.} =
  if d.pos == d.used:
    if d.eof: return '\0'
    if d.input.readDataStrImpl == nil and d.input.readDataImpl == nil:
      reject(ioFailure, "stream does not support reads")
    try:
      d.used = d.input.readDataStr(d.buf, 0 .. chunk - 1)
    except: reject(ioFailure, "stream read failed")
    if d.used < 0 or d.used > chunk: reject(ioFailure, "invalid stream read length")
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

proc token(d: var Reader): string {.raises: SerdeFailure.} =
  # Only find scalar boundaries here. The in-memory scanner validates syntax,
  # numeric ranges, Unicode and escapes, including across chunk boundaries.
  result = ""
  if d.peek() == '"':
    inc d.pos
    result.add '"'
    var escaped = false
    while true:
      let c = d.raw()
      if c == '\0': reject(invalidSyntax, "unterminated string")
      result.add c
      inc d.pos
      if escaped: escaped = false
      elif c == '"': break
      elif c == '\\': escaped = true
  else:
    while true:
      let c = d.raw()
      if c in {'\0', ' ', '\t', '\r', '\n', ',', ':', '[', ']', '{', '}', '"'}: break
      result.add c
      inc d.pos
    if result.len == 0: reject(wrongType, "expected scalar")

proc scalar[T](d: var Reader; t: typedesc[T]): T {.untyped, raises: SerdeFailure.} =
  let text = d.token()
  case fromJson(text, T)
  of Ok(v): result = v
  of Err(e): reject(e.kind, e.message)

proc readBool*(d: var Reader): bool {.raises: SerdeFailure.} = d.scalar(bool)
proc readString*(d: var Reader): string {.raises: SerdeFailure.} = d.scalar(string)
proc readInt*(d: var Reader): int64 {.raises: SerdeFailure.} = d.scalar(int64)
proc readUInt*(d: var Reader): uint64 {.raises: SerdeFailure.} = d.scalar(uint64)
proc readFloat*[F: SomeFloat](d: var Reader; t: typedesc[F]): F {.untyped, raises: SerdeFailure.} = d.scalar(F)
proc readPresence*(d: var Reader): bool {.raises: SerdeFailure.} =
  result = d.peek() != 'n'
  if not result and d.token() != "null": reject(invalidSyntax, "expected null")
proc skipScalar(d: var Reader) {.raises: SerdeFailure.} = validateScalar(d.token())
proc skipKey(d: var Reader) {.raises: SerdeFailure.} = discard d.readString()
proc finishRead*(d: var Reader) {.raises: SerdeFailure.} =
  if d.peek() != '\0': reject(trailingData, "expected end of input")

include framing

proc readJson*[T: Deserializable[Reader]](input: Stream; t: typedesc[T]): Result[T, SerdeError] {.untyped.} =
  ## Read through EOF. No TextSpan or references into the refill buffer.
  var d: Reader
  initReader(d, input)
  result = decode(d, T)

proc readJsonArray*[T: Deserializable[Reader]; C](input: Stream; t: typedesc[T]; state: var C;
    consume: proc (state: var C; item: sink T) {.raises: SerdeFailure.}): Result[int, SerdeError] {.untyped.} =
  ## Deliver items synchronously. An error does not roll back earlier items.
  var d: Reader
  initReader(d, input)
  try:
    let n = d.readSeries(T, state, consume)
    d.finishRead()
    result = ok[int, SerdeError](n)
  except SerdeFailure as e: result = err[int, SerdeError](diagnostic(e))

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

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; value: T): Result[int, SerdeError] {.untyped.} =
  ## Byte count on success. A failing write may leave a prefix in the stream.
  var s = writer(Output(stream: output))
  result = encode(s, value)

proc writeJson*[T: Serializable[JsonWriter[Output]]](output: Stream; doc: Borrowed[T, char]): Result[int,
    SerdeError] {.untyped.} =
  var s = writer(doc.source, Output(stream: output))
  result = encode(s, doc.value)

proc writeJsonArray*[T: Serializable[JsonWriter[Output]]; C](output: Stream; count: int; state: var C;
    produce: proc (state: var C): T {.raises: SerdeFailure.}): Result[int, SerdeError] {.untyped.} =
  ## Stream a known number of items. No seq[T] or whole-document buffer.
  var s = writer(Output(stream: output))
  try:
    s.writeSeries(count, state, produce)
    result = ok[int, SerdeError](s.finishWrite())
  except SerdeFailure as e: result = err[int, SerdeError](diagnostic(e))
