import std/opt
import sersir/derive

serde:
  type Entry* = object
    id*: uint32
    name*: string
    weight*: float32
    notes*: Opt[string]
