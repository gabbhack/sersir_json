{.feature: "staticContracts".}
## Text output for one message.
import sersir_json/text
from sersir_json/escapetables import escapeCodes
import sersir
include boundary

type
  JsonBuffer = concept
    proc add(b: var Self; c: char) {.raises: SerdeFailure.}
    proc add(b: var Self; text: openArray[char]) {.raises: SerdeFailure.}
  IntegerBuffer[I] = concept
    proc addInt(b: var Self; n: I) {.raises: SerdeFailure.}
  FloatBuffer = concept
    proc addFloat(b: var Self; x: float32) {.raises: SerdeFailure.}
    proc addFloat(b: var Self; x: float64) {.raises: SerdeFailure.}

  WriteState = enum wantValue, pendingSome, wroteValue
  JsonWriter*[B] = object
    # Evaluate the source before the buffer in the two-argument constructor.
    case bound: bool
    of true: input: openArray[char]
    else: discard
    buf*: B
    state: WriteState
    depth: int

proc `=copy`[B](dest: var JsonWriter[B]; src: JsonWriter[B]) {.error.}

func startValue[B](s: var JsonWriter[B]) {.inline, raises: SerdeFailure.} =
  if s.state == wroteValue: reject(invalidValue, "unexpected second JSON value")
  s.state = wroteValue

func finishItem[B](s: var JsonWriter[B]; last: bool) {.inline, raises: SerdeFailure.} =
  if s.depth <= 0 or s.state != wroteValue: reject(invalidValue, "incomplete JSON item")
  if last: dec s.depth
  else: s.state = wantValue

func checkGrowth[B](buf: B) {.inline, raises: SerdeFailure.} =
  # The next append can overwrite the allocation failure marker.
  when B is string:
    if string(buf).isOom: reject(outOfRange, "cannot grow JSON buffer")

proc writeBool*[B: JsonBuffer](s: var JsonWriter[B]; x: bool) {.raises: SerdeFailure.} =
  s.startValue()
  s.buf.add(if x: "true" else: "false")
  checkGrowth(s.buf)

proc writeInt*[B: IntegerBuffer[int64]](s: var JsonWriter[B]; x: int64) {.raises: SerdeFailure.} =
  s.startValue()
  s.buf.addInt x
  checkGrowth(s.buf)

proc writeUInt*[B: IntegerBuffer[uint64]](s: var JsonWriter[B]; x: uint64) {.raises: SerdeFailure.} =
  s.startValue()
  s.buf.addInt x
  checkGrowth(s.buf)

proc writeFloat*[B: FloatBuffer; F: SomeFloat](s: var JsonWriter[B]; x: F) {.raises: SerdeFailure.} =
  if not (float64(x) > NegInf and float64(x) < Inf): reject(invalidValue, "non-finite float")
  s.startValue()
  when F is float32: s.buf.addFloat float32(x)
  else: s.buf.addFloat float64(x)
  checkGrowth(s.buf)

include escapechars

iterator escapes(text: openArray[char]; first: int; nonAscii: var bool): int =
  # Don't re-enter the word scanner after every consecutive escape.
  var i = first
  while i >= 0 and i < text.len:
    yield i
    inc i
    let run = i
    while i >= 0 and i < text.len:
      let c = text[i]
      if escapeCodes[ord(c)] != '\0': break
      if c >= '\x80': nonAscii = true
      inc i
      if i - run == 8:
        var high = false
        i = scanRun(text, i, high)
        nonAscii = nonAscii or high
        break

const MaxEscapeLen = 6 # \u00xx

type EscapeBlock = array[256, char]

func putEscape(dst: var EscapeBlock; pos: int; c: char): int
    {.inline, requires: pos >= 0 and pos <= 250, ensures: result >= 2 and result <= 256.} =
  let code = escapeCodes[ord(c)]
  dst[pos] = '\\'
  dst[pos + 1] = code
  if code == 'u':
    dst[pos + 2] = '0'
    dst[pos + 3] = '0'
    dst[pos + 4] = digits[ord(c) shr 4]
    dst[pos + 5] = digits[ord(c) and 15]
    result = pos + 6
  else: result = pos + 2

proc appendEscaped[B: JsonBuffer](buf: var B; text: openArray[char]; first: int) {.raises: SerdeFailure.} =
  # Strings expose read-only views. Batch small fragments in local storage;
  # send long plain runs straight to the destination as borrowed slices.
  var chunk = default(EscapeBlock)
  var used = 0
  template flush() =
    if used != 0:
      buf.add chunk.toOpenArray(0, used - 1)
      used = 0
  var run = 0
  var unused = false
  for i in escapes(text, first, unused):
    if i < 0 or i >= text.len or run < 0 or run > i: reject(outOfRange, "invalid escape offset")
    # Flush whole runs so neither UTF-8 nor an escape is split across slices.
    if chunk.len - used < (i - run) + MaxEscapeLen:
      flush()
      if i > run: buf.add text.toOpenArray(run, i - 1)
    else:
      if used < 0: reject(outOfRange, "invalid escape buffer")
      for j in run ..< i:
        if used < 0 or used >= chunk.len: reject(outOfRange, "invalid escape block")
        chunk[used] = text[j]
        inc used
    if used < 0 or used > 250: reject(outOfRange, "invalid escape buffer")
    used = putEscape(chunk, used, text[i])
    run = i + 1
  flush()
  if run < text.len: buf.add text.toOpenArray(run, text.high)

proc escapeBody[B: JsonBuffer](buf: var B; text: openArray[char]; first: int; comma,
    colon: bool) {.raises: SerdeFailure.} =
  if comma: buf.add ','
  buf.add '"'
  if first == text.len: buf.add text
  else: appendEscaped(buf, text, first)
  buf.add '"'
  if colon: buf.add ':'

proc appendQuotedString(buf: var string; text: openArray[char]; first: int; comma, colon: bool;
    high = false) {.raises: SerdeFailure.} =
  # `first` is the first byte requiring escaping, or text.len. For a string
  # destination check the full length, including punctuation, before appending.
  var size = text.len + 2 + ord(comma) + ord(colon)
  var nonAscii = high
  for i in escapes(text, first, nonAscii):
    if i < 0 or i >= text.len: reject(outOfRange, "invalid escape offset")
    case escapeCodes[ord(text[i])]
    of 'u': size += 5
    else: inc size
    if size > MaxContainerLen: reject(outOfRange, "JSON string too long")
  if nonAscii: checkUtf8(text)
  let start = buf.len
  if size > MaxContainerLen - start: reject(outOfRange, "JSON document too long")
  if start == 0 and size > buf.capacity:
    buf = newStringOfCap(size)
    if buf.isOom: reject(outOfRange, "cannot grow JSON buffer")
  escapeBody(buf, text, first, comma, colon)
  if buf.isOom or buf.len != start + size: reject(outOfRange, "cannot grow JSON buffer")

proc appendQuoted[B: JsonBuffer](buf: var B; text: openArray[char]; first: int; comma, colon: bool;
    high = false) {.raises: SerdeFailure.} =
  when B is string:
    appendQuotedString(string(buf), text, first, comma, colon, high)
  else:
    if high or first < text.len: checkUtf8(text)
    escapeBody(buf, text, first, comma, colon)

when defined(sersirJsonSimdfony) and defined(amd64) and not defined(nimNativeBackend):
  from simdfony/bytes import scanUntil2OrBelowWith
  import simdfony/execution

func firstEscape(text: openArray[char]; nonAscii: var bool): int
    {.inline, ensures: result >= 0 and result <= text.len.} =
  when declared(scanUntil2OrBelowWith):
    # Only the writer knows the whole string length. Keep escape continuations on scanRun.
    if text.len >= 512:
      let run = scanUntil2OrBelowWith(max256, text, 0, byte('"'), byte('\\'), 32'u8)
      if run.stop >= 0 and run.stop <= text.len:
        nonAscii = run.nonAscii
        return run.stop
  result = scanRun(text, 0, nonAscii)

proc quoted[B: JsonBuffer](s: var JsonWriter[B]; text: openArray[char]; comma, colon: bool) {.raises: SerdeFailure.} =
  var nonAscii = false
  let first = firstEscape(text, nonAscii)
  if colon: s.finishItem(last = false)
  else: s.startValue()
  appendQuoted(s.buf, text, first, comma, colon, nonAscii)

proc writeChars*[B: JsonBuffer](s: var JsonWriter[B]; text: openArray[char]) {.raises: SerdeFailure.} =
  s.quoted(text, false, false)

proc writeString*[B: JsonBuffer](s: var JsonWriter[B]; x: string) {.raises: SerdeFailure.} =
  s.writeChars(x)

proc serialize*[B: JsonBuffer](s: var JsonWriter[B]; part: TextSpan) {.raises: SerdeFailure.} =
  if not s.bound: reject(unsupportedValue, "TextSpan requires a document")
  if not part.fits(s.input.len): reject(invalidValue, "span outside document")
  # Spans are relative: revalidate even if a caller mixed two documents.
  let input = s.input
  s.writeChars(input.slice(part))

proc writePlainText*[B: JsonBuffer](s: var JsonWriter[B]; text: openArray[char]) {.raises: SerdeFailure.} =
  ## Optional fast path for validated, unescaped TextView bytes.
  s.startValue()
  appendQuoted(s.buf, text, text.len, false, false)

proc writePresence*[B: JsonBuffer](s: var JsonWriter[B]; present: bool) {.raises: SerdeFailure.} =
  if not present and s.state == pendingSome: reject(unsupportedValue, "some(none) is ambiguous in JSON")
  s.startValue()
  if present: s.state = pendingSome
  else: s.buf.add "null"
  checkGrowth(s.buf)

func reserveRoot(buf: var string; count, perItem: int) {.inline, raises: SerdeFailure, requires: perItem > 0.} =
  # Only seed a top-level container that normally exceeds inline capacity.
  # Cap estimates to avoid large speculative allocations and keep reused buffers.
  if buf.len == 0 and buf.capacity == capacity(""):
    buf = newStringOfCap(min(count, 4096 div perItem) * perItem)
    checkGrowth(buf)

proc beginSeq*[B: JsonBuffer](s: var JsonWriter[B]; count: int) {.raises: SerdeFailure.} =
  s.startValue()
  inc s.depth
  when B is string:
    if count >= 8: reserveRoot(string(s.buf), count, 8)
  s.buf.add '['
  checkGrowth(s.buf)
proc writeElement*[B: JsonBuffer](s: var JsonWriter[B]; index: ElementPosition) {.raises: SerdeFailure.} =
  s.finishItem(last = false)
  if int(index) != 0: s.buf.add ','
  checkGrowth(s.buf)
proc endSeq*[B: JsonBuffer](s: var JsonWriter[B]) {.raises: SerdeFailure.} =
  s.finishItem(last = true)
  s.buf.add ']'
  checkGrowth(s.buf)

proc beginRecord*[B: JsonBuffer](s: var JsonWriter[B]; count: int) {.raises: SerdeFailure.} =
  s.startValue()
  inc s.depth
  when B is string:
    if count >= 3: reserveRoot(string(s.buf), count, 32)
  s.buf.add '{'
  checkGrowth(s.buf)
proc writeField*[B: JsonBuffer](s: var JsonWriter[B]; index: RecordPosition; name: string) {.raises: SerdeFailure.} =
  s.quoted(name, int(index) != 0, true)

template keyLiteral(name: static[string]; witness: typed): string {.plugin: "keyliteral".}

proc appendKey[B: JsonBuffer](s: var JsonWriter[B]; index: RecordPosition; fragment: string) {.inline,
    raises: SerdeFailure.} =
  if fragment.len == 0: reject(invalidValue, "invalid UTF-8")
  s.finishItem(last = false)
  let key = if int(index) == 0: fragment.toOpenArray(1, fragment.high) else: fragment.toOpenArray()
  when B is string:
    if key.len > MaxContainerLen - string(s.buf).len: reject(outOfRange, "JSON document too long")
  s.buf.add key
  checkGrowth(s.buf)

template writeStaticField*[B: JsonBuffer](s: var JsonWriter[B]; index: RecordPosition; name: static[string]) =
  ## Prequote a schema literal, omitting the comma only at runtime index zero.
  appendKey(s, index, keyLiteral(name, (B, )))

proc endRecord*[B: JsonBuffer](s: var JsonWriter[B]) {.raises: SerdeFailure.} =
  s.finishItem(last = true)
  s.buf.add '}'
  checkGrowth(s.buf)
func recordMode*[B](s: JsonWriter[B]): NamedLayout = NamedLayout()

func writer*[B](buf: sink B): JsonWriter[B] = JsonWriter[B](bound: false, buf: buf)

# Only the source view is read-only. Construct a fresh mutable writer at the
# call site and evaluate each argument exactly once.
template writer*[B](source: openArray[char]; output: B): JsonWriter[B] =
  JsonWriter[B](bound: true, input: source, buf: output)

func finishValue*[B](s: var JsonWriter[B]) {.inline, raises: SerdeFailure.} =
  if s.depth != 0 or s.state != wroteValue: reject(invalidValue, "expected a complete JSON value")
  s.state = wantValue

func finishWrite*(s: var JsonWriter[string]): string {.raises: SerdeFailure.} =
  s.finishValue()
  checkGrowth(s.buf)
  result = move(s.buf)

proc toJson*[T: Serializable[JsonWriter[string]]](value: T): string {.raises: SerdeFailure.} =
  ## Encode one owned JSON document. Text must be UTF-8.
  var s = writer("")
  serialize(s, value)
  result = s.finishWrite()

proc toJson*[T: Serializable[JsonWriter[string]]](doc: Borrowed[T, char]): string {.raises: SerdeFailure.} =
  ## Preserve the document context while serializing its TextSpan fields.
  var s = writer(doc.source, "")
  serialize(s, doc.value)
  result = s.finishWrite()

template reuse(s: var JsonWriter[string]; output: var string; body: void) =
  swap(s.buf, output)
  try:
    s.buf.setLen(0)
    checkGrowth(s.buf)
    body
    output = s.finishWrite()
  except SerdeFailure as failure:
    s.buf.setLen(0)
    # Clearing a buffer shared with the exception can itself run out of memory.
    if s.buf.len == 0: swap(s.buf, output)
    raise failure

proc toJsonInto*[T: Serializable[JsonWriter[string]]](output: var string; value: T) {.raises: SerdeFailure.} =
  ## Overwrite a separate string with compact JSON. On failure the string is empty.
  var s = writer("")
  s.reuse(output): serialize(s, value)

proc toJsonInto*[T: Serializable[JsonWriter[string]]](output: var string; doc: Borrowed[T, char])
    {.raises: SerdeFailure.} =
  ## Resolve `TextSpan` fields against `doc.source` while writing to a separate string.
  var s = writer(doc.source, "")
  s.reuse(output): serialize(s, doc.value)
