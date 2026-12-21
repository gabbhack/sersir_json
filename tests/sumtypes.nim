## Only the outer type is imported by the consumer, not the sum or its labels.
import sersir/derive

serde:
  type
    Action*[T] {.renameAll(SnakeCase).} = object
      case
      of NoOp: discard
      of NamedOne, NamedTwo: value*: T
    Envelope*[T] = object
      action*: Action[T]
