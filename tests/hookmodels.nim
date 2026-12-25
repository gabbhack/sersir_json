import sersir

proc writeId*[S: Serializer](v: int; s: var S) {.raises: SerdeFailure.} = serialize(s, v + 1)
proc readId*[D: Deserializer](d: var D): int {.raises: SerdeFailure.} = deserialize(d, int) - 1

type Counter* {.serde.} = object
  id* {.serializeWith(writeId), deserializeWith(readId).}: int

func omit*(token: string): bool = true
type Item* {.serialize.} = object
  token* {.skipSerializeIf(`omit`).}: string
