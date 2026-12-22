---
title: Contributing
summary: How to build tla-zig, run its tests, and add a model to the test suite.
---

## Build and test

```shell
zig build                 # build tla-zig
zig build test            # unit tests of the native engine
./tests/check-models.sh   # every model listed in an expected.txt
```

With `TLA2TOOLS_JAR` set, `check-models.sh` runs every model on both engines and fails if they disagree. CI does the same on every push.

## The test models

| Folder | What is in it |
| --- | --- |
| `examples/` | the examples from the docs |
| `tests/models/` | one model per feature, many with a planted bug |
| `tests/tlaplus/` | ports of specs from tlaplus/Examples, with TLC's numbers on the originals |
| `tests/realworld/` | real code, vendored unmodified, and its harnesses |

Each folder has an `expected.txt` that lists each model and its exit status:

```text
# model                 exit status   engine
ring_buffer_check       0             native
raft_double_vote        1             native-release
```

The third column is optional. `native` means the model is checked by the native engine only, because the translation can't handle it yet. `native-release` also builds it with `--release`.

## Adding a model

1. Write the model in the folder that fits.
2. Run it on both engines: `tla-zig --engine both model.zig`.
3. Add a line to `expected.txt`.
4. If the engines disagree, that is a bug in tla-zig: please open an issue with the model.

## The website

This site is in `site/`. Pages are Markdown files in `site/docs/`, built to static HTML by `site/build.mjs`:

```shell
cd site
npm install
npm run build    # writes site/dist
npm run serve    # builds, then serves dist on localhost:4173
```

A GitHub Actions workflow builds and publishes it to GitHub Pages on every push that changes `site/` or `docs/llms.txt`.
