## Deliberately declare the outer type first.
import sersir

type
  One* {.serde.} = object
    two*: Two
  Two* {.serde.} = object
    three*: Three
  Three* {.serde.} = object
    four*: Four
  Four* {.serde.} = object
    five*: Five
  Five* {.serde.} = object
    six*: Six
  Six* {.serde.} = object
    seven*: Seven
  Seven* {.serde.} = object
