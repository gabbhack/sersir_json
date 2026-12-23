## Text output for one message.
import std/unicode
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

proc writeChars*[B](s: var JsonWriter[B]; text: openArray[char]) {.untyped, raises: SerdeFailure.} =
  # Append directly to the destination. An arbitrary slice may need escaping.
  if validateUtf8(text) != -1: reject(invalidValue, "invalid UTF-8")
  s.pendingSome = false
  s.buf.add '"'
  var start = 0
  for i in 0 ..< text.len:
    let c = text[i]
    if c >= ' ' and c != '"' and c != '\\': continue
    if i > start: s.buf.add text.toOpenArray(start, i-1)
    case c
    of '"': s.buf.add "\\\""
    of '\\': s.buf.add "\\\\"
    of '\n': s.buf.add "\\n"
    of '\r': s.buf.add "\\r"
    of '\t': s.buf.add "\\t"
    of '\b': s.buf.add "\\b"
    of '\f': s.buf.add "\\f"
    else:
      const digits = "0123456789abcdef"
      s.buf.add "\\u00"
      s.buf.add digits[ord(c) shr 4]
      s.buf.add digits[ord(c) and 15]
    start = i + 1
  if start < text.len: s.buf.add text.toOpenArray(start, text.len-1)
  s.buf.add '"'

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
  s.buf.add '"'
  s.buf.add text
  s.buf.add '"'

proc writePresence*[B](s: var JsonWriter[B]; present: bool) {.untyped, raises: SerdeFailure.} =
  if present: s.pendingSome = true
  elif s.pendingSome: reject(unsupportedValue, "some(none) is ambiguous in JSON")
  else: s.buf.add "null"

proc beginSeq*[B](s: var JsonWriter[B]; count: int) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  s.buf.add '['
proc writeElement*[B](s: var JsonWriter[B]; index: int) {.untyped, raises: SerdeFailure.} =
  if index != 0: s.buf.add ','
proc endSeq*[B](s: var JsonWriter[B]) {.untyped, raises: SerdeFailure.} = s.buf.add ']'

proc beginRecord*[B](s: var JsonWriter[B]; count: int) {.untyped, raises: SerdeFailure.} =
  s.pendingSome = false
  s.buf.add '{'
proc writeField*[B](s: var JsonWriter[B]; index: int; name: string) {.untyped, raises: SerdeFailure.} =
  s.writeElement(index)
  s.writeString(name)
  s.buf.add ':'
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
