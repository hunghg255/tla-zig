// Checks every model that the TLA+ translation handles with the website
// playground's engine (the translation built to WebAssembly, then
// site/playground/checker.js) and compares the answer with the native
// engine, by the same rules as `tla-zig --engine both`.
//
//   zig build && zig build wasm
//   node tests/playground-crosscheck.mjs [model.zig ...]
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { check } from "../site/playground/checker.js";
import { loadTranslator } from "../site/playground/translate.js";

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const bin = path.join(root, "zig-out/bin/tla-zig");
const translate = await loadTranslator(fs.readFileSync(path.join(root, "zig-out/web/tla-zig.wasm")));

function models() {
  const out = [];
  for (const dir of ["examples", "tests/models", "tests/tlaplus"]) {
    const list = fs.readFileSync(path.join(root, dir, "expected.txt"), "utf8");
    for (const line of list.split("\n")) {
      const m = line.match(/^(\w+)\s+\d+(\s+(\S+))?/);
      if (!m || m[3]?.startsWith("native")) continue;
      out.push(path.join(dir, `${m[1]}.zig`));
    }
  }
  return out;
}

function native(file) {
  let out;
  try {
    out = execFileSync(bin, ["--engine", "native", file], { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  } catch (e) {
    out = e.stdout;
  }
  const r = { verdict: "pass", name: "", distinct: null, trace: null };
  let m;
  if ((m = out.match(/Error: Invariant (\w+) is violated/))) r.verdict = "invariant", (r.name = m[1]);
  else if (/panicked:/.test(out)) r.verdict = "panic";
  else if ((m = out.match(/Temporal property (\S+)/))) r.verdict = "property", (r.name = m[1]);
  else if (/did not finish|stopped after/.test(out)) r.verdict = "incomplete";
  if ((m = out.match(/(\d+) distinct states found/))) r.distinct = Number(m[1]);
  const states = [...out.matchAll(/^State (\d+):/gm)];
  if (states.length) r.trace = states.length - (r.verdict === "panic" && / panics: /.test(out) ? 1 : 0);
  return r;
}

let failures = 0;
const files = process.argv.length > 2 ? process.argv.slice(2) : models();
for (const file of files) {
  const t = translate(path.basename(file), fs.readFileSync(path.resolve(root, file), "utf8"));
  if (!t.ok) {
    console.log(`FAIL ${file}: translation: ${t.message}`);
    failures++;
    continue;
  }
  const start = performance.now();
  let w;
  try {
    w = check(t.tla, t.cfg, { maxStates: 1_000_000 });
  } catch (e) {
    console.log(`FAIL ${file}: playground engine: ${e.stack}`);
    failures++;
    continue;
  }
  const ms = Math.round(performance.now() - start);
  const n = native(file);
  const wtrace = w.trace.length;
  let why = "";
  if (n.verdict !== w.verdict) why = `verdict ${n.verdict} vs ${w.verdict}`;
  else if (n.verdict === "pass" && n.distinct !== w.distinct) why = `distinct states ${n.distinct} vs ${w.distinct}`;
  else if ((n.verdict === "invariant" || n.verdict === "panic") && n.trace !== wtrace) why = `trace length ${n.trace} vs ${wtrace}`;
  if (why) {
    console.log(`FAIL ${file}: ${why}`);
    failures++;
  } else {
    console.log(`ok   ${file}: ${w.verdict}${w.name ? ` ${w.name}` : ""}, ${w.distinct} distinct states, ${ms} ms`);
  }
}
console.log(failures ? `\n${failures} models disagree` : `\nAll ${files.length} models agree with the native engine.`);
process.exit(failures ? 1 : 0);
