---
title: Contributing
summary: How to build tla-zig, run its tests, and add a model to the test suite.
---

## Build and test

```shell
zig build                 # build tla-zig
zig build test            # unit tests of the native engine
./tests/cli/check.sh      # what the command says, and its exit status
./tests/check-models.sh   # every model listed in an expected.txt
```

With `TLA2TOOLS_JAR` set, `check-models.sh` runs every model on both engines and fails if they disagree. CI does the same on every push.

## The test models

| Folder | What is in it |
| --- | --- |
| `examples/` | the examples from the docs |
| `tests/cli/` | what the command says and its exit status |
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

This site is in `site/`. Pages are Markdown files in `site/docs/`, built to static HTML by `site/build.mjs`. The playground needs the translation built to WebAssembly first:

```shell
zig build wasm   # writes zig-out/web/tla-zig.wasm
cd site
npm install
npm run build    # writes site/dist
npm run serve    # builds, then serves dist on localhost:4173
```

A GitHub Actions workflow builds and publishes it to GitHub Pages when the site, the sources or the examples change.

### Translations

The docs are in English and Vietnamese. The Vietnamese page for `docs/<page>.md` is `docs/vi/<page>.md`, and it holds only the prose: a line with `[[code]]` takes the next code block of the English page. When you add a heading or a code block to an English page, add it to the Vietnamese one too, or the build fails. The words around the content (menus, buttons) are in `site/ui.mjs`, and what the playground says while it runs is in `site/playground/words.js`.

## The playground

The playground runs tla-zig's TLA+ translation, compiled to WebAssembly from `src/wasm.zig`, and checks the result with `site/playground/checker.js`, a small checker for the TLA+ that the translation writes. It is a third engine, so it is held to the same standard as the other two: `tests/playground-crosscheck.mjs` runs every model that translates and fails if the playground disagrees with the native engine on the verdict, the number of distinct states or the length of the counterexample.

```shell
zig build && zig build wasm
node tests/playground-crosscheck.mjs
```

CI runs it on every push.
