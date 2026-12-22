// Loads the tla-zig translation (src/wasm.zig, built to WebAssembly) and
// turns a Zig model into a TLA+ module and config. Works in the browser
// and in Node.
export async function loadTranslator(bytes) {
  const { instance } = await WebAssembly.instantiate(bytes, {});
  const x = instance.exports;
  const enc = new TextEncoder();
  const dec = new TextDecoder();

  const put = (s) => {
    const b = enc.encode(s);
    const p = x.alloc(Math.max(b.length, 1));
    if (!p) throw new Error("out of memory");
    new Uint8Array(x.memory.buffer, p, b.length).set(b);
    return [p, b.length];
  };

  return function translate(fileName, source) {
    const [np, nl] = put(fileName);
    const [sp, sl] = put(source);
    const ok = x.translate(np, nl, sp, sl);
    x.free(np, Math.max(nl, 1));
    x.free(sp, Math.max(sl, 1));
    if (!ok) throw new Error("The translation ran out of memory.");
    return JSON.parse(dec.decode(new Uint8Array(x.memory.buffer, x.resultPtr(), x.resultLen())));
  };
}
