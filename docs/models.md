# Nested models

## Read a shipping address

Read the fields a shipping label needs. The reader validates and skips
the extra `country` field inside `shipTo`.

```nim
import sersir, sersir_json
import std/syncio

type
  Address {.deserialize.} = object
    city: string
  Order {.deserialize.} = object
    orderId: int
    shipTo: Address

let input = """{
  "orderId": 731,
  "shipTo": {"city": "Portland", "country": "US"}
}"""

try:
  let order = fromJson(input, Order)
  echo "Ship order ", order.orderId, " to ", order.shipTo.city
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `Ship order 731 to Portland`

Put `denyUnknownFields` on `Address` to reject extra address keys, or
`onUnknownKeys(report)` to observe them. Each record controls its own
policy. The path for a missing city is `/shipTo/city`.

When splitting the program into modules, import `sersir` with the model
declarations. Import `sersir` and `sersir_json` where you read or write.
Use `{.serde.}` for both directions or `{.serialize.}` for output only.

## Handle a delivery update

Each status carries different data. Use a native sum to select a
constructor from the outer key. Here `TextView` can share the input
string for the tracking number.

```nim
import sersir, sersir_json
import std/syncio

type Delivery[T] {.serde.} = object
  case
  of Pending: discard
  of Shipped: tracking: T
  of Cancelled: reason: string

let input = """{"Shipped":{"tracking":"PK731"}}"""
try:
  let update = fromJsonView(input, Delivery[TextView])
  case update
  of Pending(): echo "Waiting for dispatch"
  of Shipped(code): echo "Track ", $code
  of Cancelled(reason): echo reason
except SerdeFailure as failure:
  echo diagnostic(failure).message
```

Output: `Track PK731`

The default layout accepts exactly one constructor key. Unknown,
repeated or extra tags fail. Even `Pending()` carries an empty object,
`{"Pending":{}}`.

| JSON shape | Model option |
|---|---|
| `{"Shipped":{"tracking":"PK731"}}` | Default external tag |
| `{"state":"Shipped","tracking":"PK731"}` | `tag("state")` |
| `{"state":"Shipped","data":{"tracking":"PK731"}}` | `tag("state"), content("data")` |
| `{"tracking":"PK731"}` | `untagged` with distinct branch keys |

Internal and adjacent tags must come first. Use an ordinary
`case kind: K` selector if the tag can arrive after the payload.
See [named layouts](https://github.com/gabbhack/sersir/blob/06758861763ceab02e776ac3c567645825c6c323/docs/models.md#choose-a-named-sum-layout)
for the full rules.
