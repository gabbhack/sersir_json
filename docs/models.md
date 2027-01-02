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

A missing city gives `missingField` at `/shipTo/city`. To reject `country`,
set [`denyUnknownFields`](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/annotations.md#unknown-keys)
on `Address`. Setting it on `Order` only checks the top-level keys.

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

For a pending shipment, try `{"Pending":{}}`. If the service puts
`"state":"Shipped"` beside `tracking`, choose a [named layout](https://github.com/gabbhack/sersir/blob/5b3984ab14894e2879903ced3c46c3feb0b72852/docs/models.md#choose-a-named-sum-layout)
that matches the order of the fields.
