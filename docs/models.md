# Nested models

The model module needs only `sersir`. The client chooses the adapter
and the concrete text representation. This example retains the JSON input.

```nim
import sersir_json
import sersir
import std/assertions

type
  Outcome[T, E] {.serde.} = object
    case
    of Pending: discard
    of Ready: data: T
    of Failed: reason: E
  Header[Id: SomeSignedInt] {.serde.} = object of RootObj
    id: Id
  Reply[T] {.serde.} = object of Header[int]
    outcome: Outcome[T, string]
let wire = """{"id":7,"outcome":{"Ready":{"data":"hello"}}}"""
case fromJsonView(wire, Reply[TextView])
of Ok(r):
  case r.outcome
  of Ready(data):
    assert data.sharesInput
    assert data.chars[0] == 'h'
  else: assert false
  case toJson(r)
  of Ok(text): assert text == wire
  of Err(e): assert false, e.message
of Err(e): assert false, e.message
```

A native sum uses exactly one external tag. Unrecognized or additional tags
fail, even when the payload permits unknown fields. Empty constructors use
an empty object. Ordinary `case kind: ...` objects keep the tag in the object;
the tag can follow its payload. `untagged` infers the branch from keys.

Both `{.serde.}` and `deriveSerde` support field aliases, defaults, directional
skips and hooks. Marked readers skip unknown fields; explicitly registered
readers reject them by default. Use `onUnknownKeys` to override the policy.
See [wire fixtures](../tests/tmodels.nim) and [annotation tests](../tests/tderive.nim).
