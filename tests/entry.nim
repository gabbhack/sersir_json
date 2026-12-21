import std/opt
import sersir

type Entry* {.serde.} = object
  id*: uint32
  name*: string
  weight*: float32
  notes*: Opt[string]
