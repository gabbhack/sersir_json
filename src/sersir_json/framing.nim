## Shared record/array grammar for both cursors. Include after the scalar operations.
func recordMode*(d: Reader): NamedLayout = NamedLayout()

proc peekKind*(d: var Reader): ValueKind {.raises: SerdeFailure.} =
  ## Inspect the kind of the next JSON value without consuming it.
  let c = d.peek()
  case c
  of 'n': result = vkNull
  of 't', 'f': result = vkBool
  of '-', '0'..'9': result = vkNumber
  of '"': result = vkString
  of '[': result = vkArray
  of '{': result = vkObject
  of '\0': reject(invalidSyntax, "unexpected end of input")
  else: reject(invalidSyntax, "expected a JSON value")

proc enter(d: var Reader; c: char) {.raises: SerdeFailure.} =
  if d.depth >= min(128, d.limits.maxDepth): reject(outOfRange, "container depth exceeded")
  let got = d.peek()
  if got != c: d.unexpectedValue(got, "expected " & $c)
  inc d.pos
  inc d.depth

proc more(d: var Reader; index: int; closing: char): bool {.raises: SerdeFailure.} =
  let c = d.peek()
  if c == closing: return false
  if c == '\0': reject(invalidSyntax, "unexpected end of input")
  if index != 0 and c != ',': reject(invalidSyntax, "expected ,")
  if index >= d.limits.maxItems or d.limits.maxTotalItems == 0:
    reject(outOfRange, "container item limit exceeded")
  if index != 0: inc d.pos
  if closing == '}' and d.peek() != '"': reject(invalidSyntax, "expected object key")
  dec d.limits.maxTotalItems
  result = true

proc openSeq*(d: var Reader): ContainerSize {.raises: SerdeFailure.} =
  d.enter('[')
  result = UnknownCount()
proc nextElement*(d: var Reader; index: ElementPosition; count: ContainerSize): bool {.raises: SerdeFailure.} =
  if not d.more(int(index), ']'): return false
  if d.peek() in {'\0', ',', ']', '}', ':'}: reject(invalidSyntax, "expected array item")
  result = true
proc closeSeq*(d: var Reader) {.raises: SerdeFailure.} =
  d.expect(']')
  dec d.depth
proc openRecord*(d: var Reader) {.raises: SerdeFailure.} = d.enter('{')
proc nextField*(d: var Reader; index: RecordPosition; count: int): NamedField {.raises: SerdeFailure.} =
  if not d.more(int(index), '}'): return NameEnd()
  let name = d.readString()
  d.expect(':')
  result = ByName(name: name)
proc closeRecord*(d: var Reader) {.raises: SerdeFailure.} =
  d.expect('}')
  dec d.depth

proc skipValue*(d: var Reader) {.raises: SerdeFailure.} =
  case d.peek()
  of '[':
    let count = d.openSeq()
    var i = 0
    while d.nextElement(ElementPosition(i), count):
      d.skipValue()
      inc i
    d.closeSeq()
  of '{':
    d.openRecord()
    var i = 0
    while d.more(i, '}'):
      d.skipKey()
      d.expect(':')
      d.skipValue()
      inc i
    d.closeRecord()
  else: d.skipScalar()

proc readDocument[T: Deserializable[Reader]](d: var Reader; t: typedesc[T]): T {.raises: SerdeFailure.} =
  if d.peek() == '\0': reject(invalidSyntax, "expected a JSON value")
  let value = deserialize(d, T)
  if d.depth != 0: reject(invalidSyntax, "unfinished container")
  d.finishRead()
  result = ensureMove(value)
