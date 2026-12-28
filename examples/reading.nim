import sersir, sersir_json
import std/[assertions, syncio]

type Order {.serde.} = object
  orderId {.aliases("id").}: int
  status: string

let input = """{"id":731,"status":"paid"}"""
try:
  let order = fromJson(input, Order)
  let current = toJson(order)
  assert current == """{"orderId":731,"status":"paid"}"""
  let copy = fromJson(current, Order)
  assert copy.orderId == order.orderId and copy.status == order.status
  echo current
except SerdeFailure as failure:
  let e = diagnostic(failure)
  echo e.kind, " at ", e.path, " ", e.message
