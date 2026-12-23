## Text output for one message.
import sersir_json/text
import sersir
include boundary

type
  JsonWriter*[B] = object
    buf*: B
    pendingSome: bool
    case bound: bool
    of true: input: openArray[char]
    else: discard

proc writeBool*[B](s: var JsonWriter[B]; x: bool) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  s.buf.add(if x: "true" else: "false")

proc writeInt*[B](s: var JsonWriter[B]; x: int64) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  s.buf.addInt x

proc writeUInt*[B](s: var JsonWriter[B]; x: uint64) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  s.buf.addInt x

proc writeFloat*[B; F: SomeFloat](s: var JsonWriter[B]; x: F) {.untyped, raises: SerdeFailure.} =
  if not (float64(x) > NegInf and float64(x) < Inf): reject(invalidValue, "non-finite float")
  s.pendingSome = false
  s.buf.addFloat x

include escapechars

iterator escapes(text: openArray[char]; first: int; nonAscii: var bool): int =
  # Don't re-enter the word scanner after every consecutive escape.
  var i = first
  while i < text.len:
    yield i
    inc i
    let run = i
    while i < text.len:
      let c = text[i]
      if c < ' ' or c == '"' or c == '\\': break
      if c >= '\x80': nonAscii = true
      inc i
      if i - run == 8:
        var high = false
        i = scanRun(text, i, high)
        nonAscii = nonAscii or high
        break

proc appendQuoted[B](buf: var B; text: openArray[char]; first: int; comma, colon: bool; high = false) {.untyped,
    raises: SerdeFailure.} =
  # `first` is the first byte requiring escaping, or text.len. For a string
  # destination reserve once, including punctuation, and fill the new tail.
  when B is string:
    var size = text.len + 2 + ord(comma) + ord(colon)
    var nonAscii = high
    for i in escapes(text, first, nonAscii):
      case escapeCode(text[i])
      of 'u': size += 5
      else: inc size
      if size > MaxContainerLen: reject(outOfRange, "JSON string too long")
    if nonAscii: checkUtf8(text)
    let start = buf.len
    if size > MaxContainerLen - start: reject(outOfRange, "JSON document too long")
    let dst = beginStore(buf, start + size, start)
    if dst == nil: reject(outOfRange, "cannot grow JSON buffer")
    var pos = 0
  else:
    if high or first < text.len: checkUtf8(text)
  template put(c: char) =
    when B is string:
      dst[pos] = c
      inc pos
    else: buf.add c
  template copyRun(a, b: int) =
    if b > a:
      when B is string:
        copyMem(addr dst[pos], addr text[a], b - a)
        pos += b - a
      else: buf.add text.toOpenArray(a, b - 1)
  if comma: put(',')
  put('"')
  var run = 0
  var unused = false
  for i in escapes(text, first, unused):
    let c = text[i]
    let code = escapeCode(c)
    copyRun(run, i)
    put('\\')
    put(code)
    if code == 'u':
      put('0')
      put('0')
      put(digits[ord(c) shr 4])
      put(digits[ord(c) and 15])
    run = i + 1
  copyRun(run, text.len)
  put('"')
  if colon: put(':')
  when B is string: endStore(buf)

proc quoted[B](s: var JsonWriter[B]; text: openArray[char]; comma, colon: bool) {.untyped, raises: SerdeFailure.} =
  var nonAscii = false
  let first = scanRun(text, 0, nonAscii)
  s.pendingSome = false
  appendQuoted(s.buf, text, first, comma, colon, nonAscii)

proc writeChars*[B](s: var JsonWriter[B]; text: openArray[char]) {.untyped, raises: SerdeFailure.} =
  s.quoted(text, false, false)

proc writeString*[B](s: var JsonWriter[B]; x: string) {.untyped, raises: SerdeFailure.} =
  s.writeChars(x)

proc serialize*[B](s: var JsonWriter[B]; part: TextSpan) {.untyped, raises: SerdeFailure.} =
  if not s.bound: reject(unsupportedValue, "TextSpan requires a document")
  if not part.fits(s.input.len): reject(invalidValue, "span outside document")
  # Spans are relative: revalidate even if a caller mixed two documents.
  let input = s.input
  s.writeChars(input.slice(part))

proc writePlainText*[B](s: var JsonWriter[B]; text: openArray[char]) {.untyped, raises: SerdeFailure.} =
  ## Optional fast path for validated, unescaped TextView bytes.
  s.pendingSome = false
  appendQuoted(s.buf, text, text.len, false, false)

proc writePresence*[B](s: var JsonWriter[B]; present: bool) {.untyped, raises: SerdeFailure.} =
  if present: s.pendingSome = true
  elif s.pendingSome: reject(unsupportedValue, "some(none) is ambiguous in JSON")
  else: s.buf.add "null"

proc reserveRoot(buf: var string; count, perItem: int) {.inline.} =
  # Only seed a top-level container that normally exceeds inline capacity.
  # Cap estimates to avoid large speculative allocations and keep reused buffers.
  if buf.len == 0 and buf.capacity == capacity(""):
    buf = newStringOfCap(min(count, 4096 div perItem) * perItem)

proc beginSeq*[B](s: var JsonWriter[B]; count: int) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  when B is string:
    if count >= 8: reserveRoot(s.buf, count, 8)
  s.buf.add '['
proc writeElement*[B](s: var JsonWriter[B]; index: int) {.untyped, raises: SerdeFailure.} =
  if index != 0: s.buf.add ','
proc endSeq*[B](s: var JsonWriter[B]) {.untyped, raises: SerdeFailure.} = s.buf.add ']'

proc beginRecord*[B](s: var JsonWriter[B]; count: int) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  when B is string:
    if count >= 3: reserveRoot(s.buf, count, 32)
  s.buf.add '{'
proc writeField*[B](s: var JsonWriter[B]; index: int; name: string) {.untyped, raises: SerdeFailure.} =
  s.quoted(name, index != 0, true)

template keyLiteral(name: static[string]): string {.plugin: "keyliteral".}

proc appendKey[B](s: var JsonWriter[B]; index: int; fragment: string) {.untyped, raises: SerdeFailure.} =
  if fragment.len == 0: reject(invalidValue, "invalid UTF-8")
  s.pendingSome = false
  let first = ord(index == 0)
  when B is string:
    let start = s.buf.len
    let size = fragment.len - first
    if size > MaxContainerLen - start: reject(outOfRange, "JSON document too long")
    let dest = beginStore(s.buf, start + size, start)
    if dest == nil: reject(outOfRange, "cannot grow JSON buffer")
    copyMem(dest, readRawData(fragment, first), size)
    endStore(s.buf)
  else: s.buf.add fragment.toOpenArray(first, fragment.len - 1)

template writeStaticField*[B](s: var JsonWriter[B]; index: int; name: static[string]) {.untyped.} =
  ## Prequote a schema literal, omitting the comma only at runtime index zero.
  appendKey(s, index, keyLiteral(name))

proc endRecord*[B](s: var JsonWriter[B]) {.untyped, raises: SerdeFailure.} = s.buf.add '}'
proc namedFields*[B](s: JsonWriter[B]) = discard

proc writer*[B](buf: sink B): JsonWriter[B] = JsonWriter[B](bound: false, buf: buf)

proc writer*[B](input: openArray[char]; buf: sink B): JsonWriter[B] =
  JsonWriter[B](bound: true, input: input, buf: buf)

proc finishWrite*(s: var JsonWriter[string]): string = move(s.buf)

proc toJson*[T: Serializable[JsonWriter[string]]](value: T): string {.untyped, raises: SerdeFailure.} =
  ## Encode one owned JSON document. Text must be UTF-8.
  var s = writer("")
  result = closed(encode[string, JsonWriter[string], T])(s, value)

proc toJson*[T: Serializable[JsonWriter[string]]](doc: Borrowed[T, char]): string {.untyped, raises: SerdeFailure.} =
  ## Preserve the document context while serializing its TextSpan fields.
  var s = writer(doc.source, "")
  result = closed(encode[string, JsonWriter[string], T])(s, doc.value)

proc reuse(s: var JsonWriter[string]; output: var string) =
  output.setLen(0)
  swap(s.buf, output)

proc toJsonInto*[T: Serializable[JsonWriter[string]]](output: var string; value: T) {.untyped, raises: SerdeFailure.} =
  ## Replace a separate output buffer. A failed write leaves it empty.
  var s = writer("")
  s.reuse(output)
  output = closed(encode[string, JsonWriter[string], T])(s, value)

proc toJsonInto*[T: Serializable[JsonWriter[string]]](output: var string; doc: Borrowed[T, char])
    {.untyped, raises: SerdeFailure.} =
  ## Resolve spans in the document and reuse a separate output buffer.
  var s = writer(doc.source, "")
  s.reuse(output)
  output = closed(encode[string, JsonWriter[string], T])(s, doc.value)
