# JSON recipes

## Read dynamic keys

An inventory service uses product codes as keys. Import `sersir/maps`
to decode the whole object without declaring a field for each product.

```nim
import std/[syncio, tables]
import sersir, sersir/maps, sersir_json

let input = """{"L-42":7,"B-12":3}"""
try:
  let stock = fromJson(input, Table[string, int])
  echo stock.getOrDefault("L-42")
except SerdeFailure as failure:
  let error = diagnostic(failure)
  echo error.kind, " at ", error.path
```

Output: `7`

Change `B-12` to `L-42` to get `duplicateField at /L-42`.
When writing a table, the order of the keys can vary.

## Check a status string

A job endpoint replies with a single JSON string. Compare its text
directly with the expected status while the input is still in scope.

```nim
import std/syncio
import sersir, sersir_json

let reply = "\"ready\""
try:
  let status = borrowJsonString(reply)
  if status == "ready":
    echo "Download the report"
except SerdeFailure as failure:
  echo diagnostic(failure).kind
```

Output: `Download the report`

Keep `reply` alive and unchanged while using the slice. An escape such
as `\u0072` requires decoding, so `borrowJsonString` reports
`unsupportedValue`. Use `fromJson(reply, string)` to accept escapes.
