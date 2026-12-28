# Contributing to Sersir JSON

Run [the common adapter suite](https://github.com/gabbhack/sersir/blob/64c126ab8d16b4ae1adf5ace8e842cd4d8725036/CONTRIBUTING.md#test-one-adapter)
from this checkout. After committing a change to the package manifest,
test a clean install with `tests/pnak.sh`.

`tests/pnak.sh` installs the adapter at the local Git `HEAD` in a fresh
project. It fetches Sersir from GitHub, checks its revision against the
core checkout and verifies a standalone record reader and writer using only
Pnak's paths. The test checks that skipping long unknown keys does not allocate.
