// Runs in a Web Worker: translates the model with tla-zig's translation
// (WebAssembly), then checks the TLA+ with checker.js. The page can stop a
// long search by terminating the worker.
import { AssertFail, check, TlaError } from "./checker.js";
import { loadTranslator } from "./translate.js";

let translator = null;

async function getTranslator() {
  if (!translator) {
    const res = await fetch(new URL("../tla-zig.wasm", import.meta.url));
    translator = await loadTranslator(await res.arrayBuffer());
  }
  return translator;
}

self.onmessage = async ({ data }) => {
  const { fileName, source, maxStates } = data;
  try {
    const translate = await getTranslator();
    const t = translate(fileName, source);
    if (!t.ok) {
      self.postMessage({ type: "unsupported", ...t });
      return;
    }
    self.postMessage({ type: "translated", tla: t.tla, cfg: t.cfg, skipped: t.skipped, maybeRules: t.maybeRules });
    const r = check(t.tla, t.cfg, {
      maxStates,
      onProgress: (p) => self.postMessage({ type: "progress", ...p }),
    });
    self.postMessage({ type: "result", result: r });
  } catch (err) {
    const known = err instanceof TlaError || err instanceof AssertFail;
    self.postMessage({ type: "crash", message: known ? err.message : String(err?.stack ?? err) });
  }
};
