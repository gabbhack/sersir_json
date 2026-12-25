import std/opt
import sersir

type
  UserId* = distinct int
  User* {.serde(denyUnknownFields).} = object
    id*: UserId
    name*: string
    active*: bool
    scores*: seq[int8]
    alias* {.defaultValue.}: Opt[string]

proc serialize*[S: Serializer](s: var S; x: UserId) {.raises: SerdeFailure.} =
  if int(x) <= 0: reject(invalidValue, "expected positive id")
  serialize(s, int(x))

proc deserialize*[D: Deserializer](d: var D; t: typedesc[UserId]): UserId {.raises: SerdeFailure.} =
  let n = deserialize(d, int)
  if n <= 0: reject(invalidValue, "expected positive id")
  result = UserId(n)
