## Only the types are imported by the caller. The codec must be found by
## argument-dependent lookup; the complete-message decoys must not be.
import sersir
from sersir_json/writer import JsonWriter

type Reading* = distinct int

proc serialize*[S: Serializer](s: var S; x: Reading) {.untyped, raises: SerdeFailure.} =
  if int(x) == 0: reject(invalidValue, "empty reading")
  s.writeInt(int64(x) - 1)

proc deserialize*[D: Deserializer](d: var D; t: typedesc[Reading]): Reading {.untyped, raises: SerdeFailure.} =
  let raw = d.readInt()
  if raw == 0: reject(invalidValue, "zero on wire")
  result = Reading(raw + 1)

proc decode*[D](d: var D; t: typedesc[Reading]): Reading = panic "captured decode"
proc decodeBorrowed*[E, D](input: openArray[E]; d: var D; t: typedesc[Reading]): Borrowed[Reading, E] =
  panic "captured decodeBorrowed"
proc encode*[S](s: var S; x: Reading): string = panic "captured encode"

# Use a separate type because a stream writer returns a byte count.
type
  Packet* {.serde.} = object
    x*: Reading
  Cursor* = object
    count*: int

proc encode*[S](s: var S; x: Packet): int = panic "captured stream encode"
proc readSeries*[D, T](d: var D; t: typedesc[T]; state: var Cursor;
    consume: proc (state: var Cursor; item: sink T) {.raises: SerdeFailure.}): int =
  panic "captured readSeries"
proc writeSeries*[S, T](s: var S; n: int; state: var Cursor;
    produce: proc (state: var Cursor): T {.raises: SerdeFailure.}) =
  panic "captured writeSeries"

proc borrowed*(input: openArray[char]; value: Reading): Borrowed[Reading, char] =
  panic "captured borrowed"
proc borrowed*[E, T](input: openArray[char]; value: Reading): Borrowed[Reading, char] =
  panic "captured generic borrowed"
proc reuse*(s: var JsonWriter[string]; output: var string; x: Reading) = panic "captured reuse"
