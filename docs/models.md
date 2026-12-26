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
try:
  let r = fromJsonView(wire, Reply[TextView])
  case r.outcome
  of Ready(data):
    assert data.sharesInput
    assert data.chars[0] == 'h'
  else: assert false
  let text = toJson(r)
  assert text == wire
except SerdeFailure as e: panic diagnostic(e).message
```

The default native sum uses exactly one external tag. Unrecognized or additional tags
fail, even when the payload permits unknown fields. Empty constructors use
an empty object. Use [an internal, adjacent or untagged layout](https://github.com/gabbhack/sersir/blob/7b59be1533e29b1740c90181151a47c4baa5b8dc/docs/models.md#choose-a-named-sum-layout)
for a different wire schema. Internal and adjacent tags must come first.
Ordinary `case kind: ...` objects keep the tag in the object;
the tag can follow its payload. `untagged` infers the branch from keys.

Grouped owner markers (`{.serde(...).}`, `{.serialize(...).}`, and
`{.deserialize(...).}`) support field aliases, defaults, directional
skips and hooks. Readers skip unknown values after validating them. Set
`denyUnknownFields` to reject extras or `onUnknownKeys` to observe them.
See [wire fixtures](../tests/tmodels.nim) and [annotation tests](../tests/tderive.nim).
