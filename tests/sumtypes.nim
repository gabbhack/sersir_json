## Only the outer type is imported by the consumer, not the sum or its labels.
import sersir

type
  Action*[T] {.serde(renameAll(SnakeCase)).} = object
    case
    of NoOp: discard
    of NamedOne, NamedTwo: value*: T
  Envelope*[T] {.serde.} = object
    action*: Action[T]
