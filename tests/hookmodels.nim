import sersir

type IdCodec* = object
proc serialize*[S: Serializer](s: var S; v: int; c: typedesc[IdCodec]) {.raises: SerdeFailure.} = serialize(s, v + 1)
proc deserialize*[D: Deserializer](d: var D; t: typedesc[int]; c: typedesc[IdCodec]): int {.raises: SerdeFailure.} =
  deserialize(d, int) - 1

type Counter* {.serde.} = object
  id* {.with(IdCodec).}: int

func omit*(token: string): bool = true
type Item* {.serialize.} = object
  token* {.skipSerializeIf(`omit`).}: string
