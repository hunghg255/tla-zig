---
title: Installation
summary: Build tla-zig from source with Zig 0.17. Java is only needed for the TLC engine.
---

## Requirements

| Tool | Needed for |
| --- | --- |
| [Zig 0.17.1](https://ziglang.org/download/) or newer | everything. tla-zig is written in Zig and builds your model with it. |
| Java 11 or newer | only `--engine tlc` and `--engine both` |
| `tla2tools.jar` from the [TLA+ releases](https://github.com/tlaplus/tlaplus/releases) | only `--engine tlc` and `--engine both` |

## Build

```shell
git clone https://github.com/hunghg255/tla-zig
cd tla-zig
zig build -Doptimize=ReleaseSafe
```

The binary is `zig-out/bin/tla-zig`. Put it on your `PATH`, or call it by its path:

```shell
./zig-out/bin/tla-zig examples/bank.zig
```

## Set up TLC (optional)

The native engine needs nothing else. To also check the TLA+ translation with TLC, download `tla2tools.jar` and tell tla-zig where it is:

```shell
curl -L -o ~/tla2tools.jar https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
export TLA2TOOLS_JAR=~/tla2tools.jar
tla-zig --engine both examples/bank.zig
```

You can also pass `--tlc-jar <path>` and `--java <path>` on each run.

## Where tla-zig keeps its files

For each model, tla-zig generates a small Zig project around your file and builds it in `~/.cache/tla-zig`. A second run of an unchanged model starts at once. Deleting that folder is always safe.

## Check that it works

```shell
zig build test
./tests/check-models.sh
```

The second command runs every model listed in an `expected.txt` and compares the result. With `TLA2TOOLS_JAR` set it runs each model on both engines.
