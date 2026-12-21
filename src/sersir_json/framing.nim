## Shared record/array grammar for both cursors. Include after the scalar operations.
proc namedFields*(d: Reader) = discard
proc openSeq*(d: var Reader): int {.raises: SerdeFailure.} =
  d.expect('[', wrongType)
  result = -1
proc nextElement*(d: var Reader; index, count: int): bool {.raises: SerdeFailure.} =
  if d.peek() == ']': return false
  if index != 0: d.expect(',')
  if d.peek() in {'\0', ',', ']', '}', ':'}: reject(invalidSyntax, "expected array item")
  result = true
proc closeSeq*(d: var Reader) {.raises: SerdeFailure.} = d.expect(']')
proc openRecord*(d: var Reader) {.raises: SerdeFailure.} = d.expect('{', wrongType)
proc nextField*(d: var Reader; index, count: int): FieldKey {.raises: SerdeFailure.} =
  if d.peek() == '}': return NoField()
  if index != 0: d.expect(',')
  let name = d.readString()
  d.expect(':')
  result = ByName(name: name)
proc closeRecord*(d: var Reader) {.raises: SerdeFailure.} = d.expect('}')

proc skip(d: var Reader; depth: int) {.raises: SerdeFailure.} =
  if depth > 128: reject(invalidSyntax, "skipped JSON exceeds depth limit")
  case d.peek()
  of '[':
    discard d.openSeq()
    var i = 0
    while d.nextElement(i, -1):
      d.skip(depth+1)
      inc i
    d.closeSeq()
  of '{':
    d.openRecord()
    var i = 0
    while d.peek() != '}':
      if i != 0: d.expect(',')
      d.skipKey()
      d.expect(':')
      d.skip(depth+1)
      inc i
    d.closeRecord()
  else: d.skipScalar()

proc skipValue*(d: var Reader) {.raises: SerdeFailure.} = d.skip(0)
