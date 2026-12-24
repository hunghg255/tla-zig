// Syntax highlighting for the website: Zig, TLA+, shell and tla-zig's
// output. Used by build.mjs and, in the browser, by the playground.

export const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

const zigKeywords = new Set(
  ("const var pub fn return if else switch while for break continue defer errdefer try catch orelse " +
    "and or struct enum union error comptime inline test unreachable undefined null true false " +
    "packed extern export noreturn anytype anyerror type void bool usingnamespace threadlocal")
    .split(" "),
);

export function highlightZig(code) {
  const re =
    /(\/\/[^\n]*)|("(?:[^"\\\n]|\\.)*")|('(?:[^'\\\n]|\\.)')|(@[A-Za-z_]\w*)|(\b\d[\d_]*(?:\.\d+)?\b)|(\b[ui]\d+\b|\busize\b|\bisize\b)|(\b[A-Za-z_]\w*\b)/g;
  let html = "";
  let last = 0;
  for (const m of code.matchAll(re)) {
    html += esc(code.slice(last, m.index));
    last = m.index + m[0].length;
    const t = esc(m[0]);
    if (m[1]) html += `<span class="c">${t}</span>`;
    else if (m[2] || m[3]) html += `<span class="s">${t}</span>`;
    else if (m[4]) html += `<span class="b">${t}</span>`;
    else if (m[5]) html += `<span class="n">${t}</span>`;
    else if (m[6]) html += `<span class="t">${t}</span>`;
    else if (zigKeywords.has(m[0])) html += `<span class="k">${t}</span>`;
    else if (/^[A-Z]/.test(m[0])) html += `<span class="t">${t}</span>`;
    else html += t;
  }
  return html + esc(code.slice(last));
}

// Output of tla-zig and TLC: make the shape of a trace visible.
export function highlightTrace(code) {
  return code
    .split("\n")
    .map((line) => {
      const e = esc(line);
      if (/^\$ /.test(line)) return `<span class="cmd">${e}</span>`;
      if (/^Error:/.test(line)) return `<span class="err">${e}</span>`;
      if (/^Both engines agree/.test(line)) return `<span class="ok">${e}</span>`;
      if (/^State \d+:/.test(line))
        return e
          .replace(/^(State \d+:)/, '<span class="st">$1</span>')
          .replace(/(panics: .*)$/, '<span class="err">$1</span>');
      if (/^Where it panicked:|^\s+\^$/.test(line)) return `<span class="err">${e}</span>`;
      if (/^\s{2}\w[\w\[\].]* = /.test(line)) return e.replace(/^(\s+)([^=]+)( = )/, '$1<span class="var">$2</span>$3');
      return e;
    })
    .join("\n");
}

export function highlightShell(code) {
  return code
    .split("\n")
    .map((l) => {
      const i = l.indexOf("#");
      if (i < 0) return esc(l);
      return esc(l.slice(0, i)) + `<span class="c">${esc(l.slice(i))}</span>`;
    })
    .join("\n");
}

export function highlight(code, lang) {
  if (lang === "zig") return highlightZig(code);
  if (lang === "text" || lang === "trace") return highlightTrace(code);
  if (lang === "shell" || lang === "sh") return highlightShell(code);
  if (lang === "tla") return highlightTla(code);
  return esc(code);
}


const tlaKeywords = new Set(
  "MODULE EXTENDS VARIABLES VARIABLE CONSTANT CONSTANTS IF THEN ELSE CASE OTHER EXCEPT LET IN TRUE FALSE BOOLEAN UNCHANGED ENABLED DOMAIN SUBSET UNION".split(" "),
);

export function highlightTla(code) {
  const re = /(\\\*[^\n]*)|("(?:[^"\\\n]|\\.)*")|(\b\d+\b)|(\\[A-Za-z]+|\/\\|\\\/|\[\]|<>|~>|==|\|->|')|(\b[A-Za-z_]\w*\b)/g;
  let html = "";
  let last = 0;
  for (const m of code.matchAll(re)) {
    html += esc(code.slice(last, m.index));
    last = m.index + m[0].length;
    const t = esc(m[0]);
    if (m[1]) html += `<span class="c">${t}</span>`;
    else if (m[2]) html += `<span class="s">${t}</span>`;
    else if (m[3]) html += `<span class="n">${t}</span>`;
    else if (m[4]) html += `<span class="k">${t}</span>`;
    else if (tlaKeywords.has(m[0]) || /^(WF|SF)_/.test(m[0])) html += `<span class="k">${t}</span>`;
    else if (m[0] === "Assert") html += `<span class="b">${t}</span>`;
    else html += t;
  }
  return html + esc(code.slice(last));
}
