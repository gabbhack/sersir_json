## Regression: gabbhack/deser#17. Deliberately declare the outer type first.
import sersir/derive

serde:
  type
    One* = object
      two*: Two
    Two* = object
      three*: Three
    Three* = object
      four*: Four
    Four* = object
      five*: Five
    Five* = object
      six*: Six
    Six* = object
      seven*: Seven
    Seven* = object
