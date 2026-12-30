## The desktop runs on one UI thread. CLI messages use English by default.
var vietnamese*: bool

template tr*(english, vietnameseText: string): string =
  (if vietnamese: vietnameseText else: english)
