// A small explicit-state model checker for the TLA+ that tla-zig's
// translation writes (src/translate.zig). It is not a general TLA+ tool: it
// reads the subset that translation produces, and checks it the way TLC
// does: breadth first, invariants on each new state, Assert as an error,
// and temporal properties under weak and strong fairness.
//
// tests/playground-crosscheck.mjs runs it on every model in the repository
// and compares the answer with the native engine.

// ------------------------------------------------------------------ values

export const NULL = Object.freeze({ toString: () => "NULL" });

/** A function whose domain is lo..lo+items.length-1 (arrays, tuples). */
class Fn {
  constructor(lo, items) {
    this.lo = lo;
    this.items = items;
  }
}

/** A record [a |-> 1, b |-> 2]. Keys keep the order they were written in. */
class Rec {
  constructor(keys, vals) {
    this.keys = keys;
    this.vals = vals;
  }
  get(k) {
    const i = this.keys.indexOf(k);
    if (i < 0) throw new TlaError(`record has no field ${k}`);
    return this.vals[i];
  }
}

/** A finite set, only used for the domains of quantifiers. */
class TSet {
  constructor(items) {
    this.items = items;
  }
}

export class TlaError extends Error {}

/** The value of a LET definition: worked out once, when it is first used. */
class Lazy {
  constructor(run) {
    this.run = run;
  }
  get() {
    if (this.run) {
      this.v = this.run();
      this.run = null;
    }
    return this.v;
  }
}

/** Assert(FALSE, msg): Zig code that panics. */
export class AssertFail extends Error {
  constructor(msg) {
    super(msg);
    this.msg = msg;
  }
}

export function keyOf(v) {
  switch (typeof v) {
    case "boolean":
      return v ? "T" : "F";
    case "number":
      return String(v);
    case "string":
      return JSON.stringify(v);
  }
  if (v === NULL) return "N";
  if (v instanceof Fn) return `F${v.lo}(${v.items.map(keyOf).join(",")})`;
  if (v instanceof Rec) {
    const order = v.keys.map((k, i) => [k, i]).sort((a, b) => (a[0] < b[0] ? -1 : 1));
    return `R(${order.map(([k, i]) => `${k}:${keyOf(v.vals[i])}`).join(",")})`;
  }
  if (v instanceof TSet) return `S(${v.items.map(keyOf).sort().join(",")})`;
  throw new TlaError(`no key for ${v}`);
}

function eq(a, b) {
  if (a === b) return true;
  if (typeof a !== "object" || typeof b !== "object" || a === NULL || b === NULL) return false;
  if (a instanceof Fn && b instanceof Fn) {
    if (a.lo !== b.lo || a.items.length !== b.items.length) {
      return a.items.length === 0 && b.items.length === 0;
    }
    for (let i = 0; i < a.items.length; i++) if (!eq(a.items[i], b.items[i])) return false;
    return true;
  }
  if (a instanceof Rec && b instanceof Rec) {
    if (a.keys.length !== b.keys.length) return false;
    for (let i = 0; i < a.keys.length; i++) {
      const j = b.keys.indexOf(a.keys[i]);
      if (j < 0 || !eq(a.vals[i], b.vals[j])) return false;
    }
    return true;
  }
  if (a instanceof TSet && b instanceof TSet) return keyOf(a) === keyOf(b);
  return false;
}

// Marks around the parts of a value that changed since the previous state.
export const MARK_START = "\u0001";
export const MARK_END = "\u0002";

/** Formats a value the way the native engine prints Zig values. */
export function formatValue(v, prev) {
  const changed = prev !== undefined && !eq(v, prev);
  const mark = (s) => (changed ? MARK_START + s + MARK_END : s);
  if (typeof v === "boolean" || typeof v === "number") return mark(String(v));
  if (typeof v === "string") return mark(`.${v}`);
  if (v === NULL) return mark("null");
  if (v instanceof Rec) {
    const same = prev instanceof Rec;
    if (changed && !same) return mark(formatValue(v)); // it was null
    const parts = v.keys.map((k, i) => `.${k} = ${formatValue(v.vals[i], same && prev.keys.includes(k) ? prev.get(k) : undefined)}`);
    return `.{ ${parts.join(", ")} }`;
  }
  if (v instanceof Fn && v.lo === 1 && v.items.length > 0) {
    // A tagged union: <<"idle">> or <<"active", 2>>. Arrays start at 0.
    const [tag, payload] = v.items;
    if (v.items.length === 1) return mark(`.${tag}`);
    const same = prev instanceof Fn && prev.items[0] === tag;
    const s = `.{ .${tag} = ${formatValue(payload, same ? prev.items[1] : undefined)} }`;
    return same ? s : mark(s);
  }
  if (v instanceof Fn) {
    if (v.items.length === 0) return mark(".{}");
    const same = prev instanceof Fn && prev.items.length === v.items.length;
    if (changed && !same) return mark(formatValue(v));
    const parts = [];
    for (let i = 0; i < v.items.length; ) {
      let j = i + 1;
      while (j < v.items.length && eq(v.items[j], v.items[i])) j++;
      const run = j - i;
      const runChanged = same && v.items.slice(i, j).some((x, k) => !eq(x, prev.items[i + k]));
      if (run >= 4) {
        const s = `${formatValue(v.items[i])} ** ${run}`;
        parts.push(runChanged ? MARK_START + s + MARK_END : s);
        i = j;
      } else {
        parts.push(formatValue(v.items[i], same ? prev.items[i] : undefined));
        i++;
      }
    }
    return `.{ ${parts.join(", ")} }`;
  }
  if (v instanceof TSet) return `{ ${v.items.map((x) => formatValue(x)).join(", ")} }`;
  return String(v);
}

// ------------------------------------------------------------------ lexer

const SYMBOLS = [
  "|->", "/\\", "\\/", "<<", ">>", "<=", ">=", "==", "->", "..", "[]", "<>", "~>",
  "=", "#", "<", ">", "+", "-", "*", "%", "(", ")", "[", "]", "{", "}", ",", ":", ".", "!", "'", "~", "@",
];

function lex(text, line0) {
  const toks = [];
  let line = line0;
  let col = 0;
  let lineHasToken = false;
  let i = 0;
  const push = (t, v) => {
    toks.push({ t, v, line, col, first: !lineHasToken });
    lineHasToken = true;
  };
  while (i < text.length) {
    const c = text[i];
    if (c === "\n") {
      line++;
      col = 0;
      lineHasToken = false;
      i++;
      continue;
    }
    if (c === " " || c === "\t" || c === "\r") {
      i++;
      col++;
      continue;
    }
    if (text.startsWith("\\*", i)) {
      while (i < text.length && text[i] !== "\n") i++;
      continue;
    }
    const start = i;
    const startCol = col;
    if (/[0-9]/.test(c)) {
      while (i < text.length && /[0-9]/.test(text[i])) i++;
      // `1..3` is a range, not a decimal number.
      const n = text.slice(start, i);
      col += i - start;
      toks.push({ t: "num", v: Number(n), line, col: startCol, first: !lineHasToken });
      lineHasToken = true;
      continue;
    }
    if (/[A-Za-z_]/.test(c)) {
      while (i < text.length && /[A-Za-z0-9_]/.test(text[i])) i++;
      const w = text.slice(start, i);
      col += i - start;
      toks.push({ t: "id", v: w, line, col: startCol, first: !lineHasToken });
      lineHasToken = true;
      continue;
    }
    if (c === '"') {
      i++;
      let s = "";
      while (i < text.length && text[i] !== '"') {
        if (text[i] === "\\") {
          i++;
          const e = text[i];
          s += e === "n" ? "\n" : e === "t" ? "\t" : e;
        } else s += text[i];
        i++;
      }
      i++;
      col += i - start;
      toks.push({ t: "str", v: s, line, col: startCol, first: !lineHasToken });
      lineHasToken = true;
      continue;
    }
    if (c === "\\") {
      // \E \A \in \div \cup, but not /\ or \/ (handled below)
      if (text[i + 1] !== "/") {
        let j = i + 1;
        while (j < text.length && /[A-Za-z]/.test(text[j])) j++;
        const w = text.slice(i, j);
        if (w.length > 1) {
          i = j;
          col += j - start;
          toks.push({ t: "op", v: w, line, col: startCol, first: !lineHasToken });
          lineHasToken = true;
          continue;
        }
      }
    }
    const sym = SYMBOLS.find((s) => text.startsWith(s, i));
    if (!sym) throw new TlaError(`unexpected character ${JSON.stringify(c)} on line ${line}`);
    i += sym.length;
    col += sym.length;
    toks.push({ t: "op", v: sym, line, col: startCol, first: !lineHasToken });
    lineHasToken = true;
  }
  return toks;
}

// ------------------------------------------------------------------ parser

const BINARY = {
  "\\/": [3, 3],
  "/\\": [3, 3],
  "=": [5, 5],
  "#": [5, 5],
  "<": [5, 5],
  ">": [5, 5],
  "<=": [5, 5],
  ">=": [5, 5],
  "\\in": [5, 5],
  "\\cup": [8, 8],
  "..": [9, 9],
  "+": [10, 10],
  "-": [11, 11],
  "%": [10, 11],
  "*": [13, 13],
  "\\div": [13, 13],
};

class Parser {
  constructor(toks) {
    this.toks = toks;
    this.i = 0;
    this.fence = -1; // tokens first on their line at or left of this column end the item
  }
  peek() {
    const t = this.toks[this.i];
    if (!t) return { t: "eof", v: "" };
    if (t.first && t.col <= this.fence) return { t: "eof", v: "" };
    return t;
  }
  next() {
    const t = this.peek();
    if (t.t === "eof") throw new TlaError("unexpected end of expression");
    this.i++;
    return t;
  }
  is(v) {
    const t = this.peek();
    return (t.t === "op" || t.t === "id") && t.v === v;
  }
  expect(v) {
    const t = this.next();
    if (t.v !== v) throw new TlaError(`expected ${v} but found ${t.v} on line ${t.line}`);
    return t;
  }

  expr(minPrec = 0) {
    let left = this.prefix();
    for (;;) {
      const t = this.peek();
      if (t.t !== "op") break;
      const p = BINARY[t.v];
      if (!p || p[0] < minPrec) break;
      this.i++;
      const right = this.expr(p[1] + 1);
      if (t.v === "/\\" || t.v === "\\/") {
        const kind = t.v === "/\\" ? "and" : "or";
        if (left.k === kind && !left.list) left = { k: kind, items: [...left.items, right] };
        else left = { k: kind, items: [left, right] };
      } else left = { k: "bin", op: t.v, l: left, r: right };
    }
    return left;
  }

  prefix() {
    const t = this.peek();
    if (t.t === "op" && (t.v === "/\\" || t.v === "\\/")) return this.junction(t.v, t.col);
    if (t.t === "op" && t.v === "~") {
      this.i++;
      return { k: "not", e: this.expr(4) };
    }
    if (t.t === "op" && t.v === "-") {
      this.i++;
      return { k: "neg", e: this.expr(12) };
    }
    if (t.t === "op" && t.v === "<>") {
      this.i++;
      if (this.is("[]")) {
        this.i++;
        return { k: "eventuallyAlways", e: this.expr(4) };
      }
      return { k: "eventually", e: this.expr(4) };
    }
    if (t.t === "op" && t.v === "[]") {
      this.i++;
      if (this.is("<>")) {
        this.i++;
        return { k: "alwaysEventually", e: this.expr(4) };
      }
      return { k: "always", e: this.expr(4) };
    }
    return this.postfix(this.primary());
  }

  junction(bullet, col) {
    const kind = bullet === "/\\" ? "and" : "or";
    const items = [];
    const outer = this.fence;
    for (;;) {
      const t = this.peek();
      if (!(t.t === "op" && t.v === bullet && t.col === col)) break;
      this.i++;
      this.fence = col;
      items.push(this.expr(0));
      this.fence = outer;
    }
    return { k: kind, items, list: true };
  }

  postfix(e) {
    for (;;) {
      const t = this.peek();
      if (t.t !== "op") return e;
      if (t.v === "[" ) {
        this.i++;
        const args = [this.expr()];
        while (this.is(",")) {
          this.i++;
          args.push(this.expr());
        }
        this.expect("]");
        e = { k: "apply", f: e, arg: args.length === 1 ? args[0] : { k: "tuple", items: args } };
      } else if (t.v === "." && this.toks[this.i + 1]?.t === "id") {
        this.i++;
        e = { k: "field", e, name: this.next().v };
      } else if (t.v === "'") {
        this.i++;
        e = { k: "prime", e };
      } else return e;
    }
  }

  binders() {
    const bs = [];
    do {
      if (bs.length) this.expect(",");
      const name = this.next().v;
      this.expect("\\in");
      bs.push({ name, set: this.expr(6) });
    } while (this.is(","));
    return bs;
  }

  primary() {
    const t = this.next();
    if (t.t === "num") return { k: "lit", v: t.v };
    if (t.t === "str") return { k: "lit", v: t.v };
    if (t.t === "id") {
      switch (t.v) {
        case "TRUE":
          return { k: "lit", v: true };
        case "FALSE":
          return { k: "lit", v: false };
        case "BOOLEAN":
          return { k: "lit", v: new TSet([false, true]) };
        case "UNCHANGED":
          return { k: "unchanged", e: this.postfix(this.primary()) };
        case "IF": {
          const c = this.expr();
          this.expect("THEN");
          const a = this.expr();
          this.expect("ELSE");
          const b = this.expr();
          return { k: "if", c, a, b };
        }
        case "LET": {
          const name = this.next().v;
          this.expect("==");
          const e = this.expr();
          this.expect("IN");
          return { k: "let", name, e, body: this.expr() };
        }
        case "CASE": {
          const arms = [];
          let other = null;
          for (;;) {
            if (this.is("OTHER")) {
              this.i++;
              this.expect("->");
              other = this.expr();
            } else {
              const c = this.expr();
              this.expect("->");
              arms.push([c, this.expr()]);
            }
            if (!this.is("[]")) break;
            this.i++;
          }
          return { k: "case", arms, other };
        }
      }
      if (this.is("(") && /^(Assert|WF_vars|SF_vars|[A-Za-z_]\w*)$/.test(t.v)) {
        this.i++;
        const args = [];
        if (!this.is(")")) {
          args.push(this.expr());
          while (this.is(",")) {
            this.i++;
            args.push(this.expr());
          }
        }
        this.expect(")");
        return { k: "call", name: t.v, args };
      }
      return { k: "id", name: t.v };
    }
    if (t.v === "(") {
      const e = this.expr();
      this.expect(")");
      return e;
    }
    if (t.v === "\\E" || t.v === "\\A") {
      const bs = this.binders();
      this.expect(":");
      return { k: t.v === "\\E" ? "exists" : "forall", bs, body: this.expr() };
    }
    if (t.v === "<<") {
      const items = [];
      if (!this.is(">>")) {
        items.push(this.expr());
        while (this.is(",")) {
          this.i++;
          items.push(this.expr());
        }
      }
      this.expect(">>");
      return { k: "tuple", items };
    }
    if (t.v === "{") {
      const items = [];
      if (!this.is("}")) {
        items.push(this.expr());
        if (this.is(":")) {
          this.i++;
          const bs = this.binders();
          this.expect("}");
          return { k: "setMap", e: items[0], bs };
        }
        while (this.is(",")) {
          this.i++;
          items.push(this.expr());
        }
      }
      this.expect("}");
      return { k: "setEnum", items };
    }
    if (t.v === "[") return this.bracket();
    throw new TlaError(`unexpected ${t.v} on line ${t.line}`);
  }

  bracket() {
    // [x \in S |-> e]   [a |-> e, ...]   [r EXCEPT !.f = v]   [S -> T]   [a: S, ...]
    const a = this.toks[this.i];
    const b = this.toks[this.i + 1];
    if (a?.t === "id" && b?.v === "\\in") {
      const bs = this.binders();
      this.expect("|->");
      const body = this.expr();
      this.expect("]");
      return { k: "fnCons", bs, body };
    }
    if (a?.t === "id" && (b?.v === "|->" || b?.v === ":")) {
      const keys = [];
      const vals = [];
      const sep = b.v;
      do {
        if (keys.length) this.expect(",");
        keys.push(this.next().v);
        this.expect(sep);
        vals.push(this.expr());
      } while (this.is(","));
      this.expect("]");
      return sep === "|->" ? { k: "rec", keys, vals } : { k: "recSet", keys, sets: vals };
    }
    const base = this.expr();
    if (this.is("EXCEPT")) {
      this.i++;
      const updates = [];
      do {
        if (updates.length) this.expect(",");
        this.expect("!");
        const path = [];
        for (;;) {
          if (this.is(".")) {
            this.i++;
            path.push({ field: this.next().v });
          } else if (this.is("[")) {
            this.i++;
            path.push({ index: this.expr() });
            this.expect("]");
          } else break;
        }
        this.expect("=");
        updates.push({ path, val: this.expr() });
      } while (this.is(","));
      this.expect("]");
      return { k: "except", base, updates };
    }
    if (this.is("->")) {
      this.i++;
      const range = this.expr();
      this.expect("]");
      return { k: "fnSet", dom: base, range };
    }
    throw new TlaError("unsupported bracket expression");
  }
}

function parseExpr(text, line0) {
  const p = new Parser(lex(text, line0));
  const e = p.expr();
  if (p.i < p.toks.length) {
    const t = p.toks[p.i];
    throw new TlaError(`unexpected ${t.v} on line ${t.line}`);
  }
  return e;
}

/** Splits a module into its VARIABLES and definitions. */
export function parseModule(tla) {
  const lines = tla.split("\n");
  const vars = [];
  const defs = new Map();
  let cur = null;
  const flush = () => {
    if (!cur) return;
    const body = cur.lines.join("\n");
    defs.set(cur.name, { name: cur.name, params: cur.params, text: body, line: cur.line, ast: null });
    cur = null;
  };
  for (let n = 0; n < lines.length; n++) {
    const l = lines[n];
    if (/^\s/.test(l) || l === "") {
      if (cur) cur.lines.push(l);
      continue;
    }
    flush();
    if (l.startsWith("----") || l.startsWith("====") || l.startsWith("EXTENDS") || l.startsWith("CONSTANT") || l.startsWith("\\*")) continue;
    const v = l.match(/^VARIABLES?\s+(.*)$/);
    if (v) {
      vars.push(...v[1].split(",").map((s) => s.trim()).filter(Boolean));
      continue;
    }
    const d = l.match(/^([A-Za-z_]\w*)\s*(?:\(([^)]*)\))?\s*==(.*)$/);
    if (!d) throw new TlaError(`can't read line ${n + 1} of the TLA+ module: ${l}`);
    cur = { name: d[1], params: d[2] ? d[2].split(",").map((s) => s.trim()) : [], lines: [" ".repeat(l.length - d[3].length) + d[3]], line: n + 1 };
  }
  flush();
  return { vars, defs };
}

export function parseConfig(cfg) {
  const c = { invariants: [], constraints: [], properties: [] };
  for (const l of cfg.split("\n")) {
    const m = l.trim().match(/^(\w+)\s+(.*)$/);
    if (!m) continue;
    if (m[1] === "INVARIANT") c.invariants.push(m[2]);
    else if (m[1] === "CONSTRAINT") c.constraints.push(m[2]);
    else if (m[1] === "PROPERTY") c.properties.push(m[2]);
  }
  return c;
}

// ------------------------------------------------------------------ evaluation

function asInt(v) {
  if (typeof v !== "number") throw new TlaError(`expected a number, got ${formatValue(v)}`);
  return v;
}

function checkSafe(n) {
  if (!Number.isSafeInteger(n)) throw new TlaError("a number is too large for the playground; use the CLI");
  return n;
}

function setItems(v) {
  if (v instanceof TSet) return v.items;
  throw new TlaError(`expected a set, got ${formatValue(v)}`);
}

class Model {
  constructor(tla, cfg) {
    const { vars, defs } = parseModule(tla);
    this.vars = vars;
    this.varIndex = new Map(vars.map((v, i) => [v, i]));
    this.defs = defs;
    this.cfg = parseConfig(cfg);
  }

  def(name) {
    const d = this.defs.get(name);
    if (!d) return null;
    if (!d.ast) d.ast = parseExpr(d.text, d.line);
    return d;
  }

  // ctx: { state: [...], next: [...] | null, init: bool, primed: bool }
  // env: bound names (quantifiers, parameters), a prototype chain.

  value(e, env, ctx) {
    switch (e.k) {
      case "lit":
        return e.v;
      case "id":
        return this.ident(e.name, env, ctx);
      case "prime":
        return this.value(e.e, env, { ...ctx, primed: true });
      case "unchanged":
        return eq(this.value(e.e, env, { ...ctx, primed: true }), this.value(e.e, env, ctx));
      case "not":
        return !this.bool(e.e, env, ctx);
      case "neg":
        return checkSafe(-asInt(this.value(e.e, env, ctx)));
      case "and":
        for (const x of e.items) if (!this.bool(x, env, ctx)) return false;
        return true;
      case "or":
        for (const x of e.items) if (this.bool(x, env, ctx)) return true;
        return false;
      case "bin":
        return this.binary(e, env, ctx);
      case "if":
        return this.bool(e.c, env, ctx) ? this.value(e.a, env, ctx) : this.value(e.b, env, ctx);
      case "case": {
        for (const [c, v] of e.arms) if (this.bool(c, env, ctx)) return this.value(v, env, ctx);
        if (e.other) return this.value(e.other, env, ctx);
        throw new TlaError("no CASE arm applies");
      }
      case "call":
        return this.call(e, env, ctx);
      case "apply": {
        const f = this.value(e.f, env, ctx);
        const x = this.value(e.arg, env, ctx);
        if (f instanceof Fn) {
          const i = asInt(x) - f.lo;
          if (i < 0 || i >= f.items.length) throw new TlaError(`${formatValue(x)} is not in the domain of the function`);
          return f.items[i];
        }
        throw new TlaError(`can't apply ${formatValue(f)}`);
      }
      case "field": {
        const r = this.value(e.e, env, ctx);
        if (!(r instanceof Rec)) throw new TlaError(`.${e.name} of a value that is not a record`);
        return r.get(e.name);
      }
      case "tuple":
        return new Fn(1, e.items.map((x) => this.value(x, env, ctx)));
      case "setEnum": {
        const items = [];
        for (const x of e.items) {
          const v = this.value(x, env, ctx);
          if (!items.some((y) => eq(y, v))) items.push(v);
        }
        return new TSet(items);
      }
      case "setMap": {
        const items = [];
        this.bindAll(e.bs, env, ctx, (sub) => {
          const v = this.value(e.e, sub, ctx);
          if (!items.some((y) => eq(y, v))) items.push(v);
          return false;
        });
        return new TSet(items);
      }
      case "rec":
        return new Rec(e.keys, e.vals.map((x) => this.value(x, env, ctx)));
      case "fnCons": {
        if (e.bs.length !== 1) throw new TlaError("functions of several arguments are not supported");
        const dom = setItems(this.value(e.bs[0].set, env, ctx));
        const lo = dom.length ? asInt(dom[0]) : 0;
        const items = dom.map((x, i) => {
          if (x !== lo + i) throw new TlaError("function domains must be ranges of integers");
          const sub = Object.create(env);
          sub[e.bs[0].name] = x;
          return this.value(e.body, sub, ctx);
        });
        return new Fn(lo, items);
      }
      case "except": {
        let v = this.value(e.base, env, ctx);
        for (const u of e.updates) {
          const path = u.path.map((p) => (p.field !== undefined ? p : { index: this.value(p.index, env, ctx) }));
          v = update(v, path, this.value(u.val, env, ctx));
        }
        return v;
      }
      case "fnSet": {
        const dom = setItems(this.value(e.dom, env, ctx));
        const range = setItems(this.value(e.range, env, ctx));
        const lo = dom.length ? asInt(dom[0]) : 0;
        let all = [[]];
        for (let i = 0; i < dom.length; i++) all = all.flatMap((p) => range.map((r) => [...p, r]));
        return new TSet(all.map((items) => new Fn(lo, items)));
      }
      case "recSet": {
        const sets = e.sets.map((s) => setItems(this.value(s, env, ctx)));
        let all = [[]];
        for (const s of sets) all = all.flatMap((p) => s.map((r) => [...p, r]));
        return new TSet(all.map((vals) => new Rec(e.keys, vals)));
      }
      case "let": {
        const sub = Object.create(env);
        sub[e.name] = new Lazy(() => this.value(e.e, env, ctx));
        return this.value(e.body, sub, ctx);
      }
      case "exists":
      case "forall": {
        const want = e.k === "exists";
        let found = !want;
        this.bindAll(e.bs, env, ctx, (sub) => {
          if (this.bool(e.body, sub, ctx) === want) {
            found = want;
            return true;
          }
          return false;
        });
        return found;
      }
    }
    throw new TlaError(`can't evaluate ${e.k} here`);
  }

  bool(e, env, ctx) {
    const v = this.value(e, env, ctx);
    if (typeof v !== "boolean") throw new TlaError(`expected TRUE or FALSE, got ${formatValue(v)}`);
    return v;
  }

  ident(name, env, ctx) {
    if (name in env) {
      const v = env[name];
      return v instanceof Lazy ? v.get() : v;
    }
    const vi = this.varIndex.get(name);
    if (vi !== undefined) {
      const src = ctx.primed ? ctx.next : ctx.state;
      const v = src?.[vi];
      if (v === undefined) throw new TlaError(`${name}${ctx.primed ? "'" : ""} has no value yet`);
      return v;
    }
    if (name === "NULL") return NULL;
    const d = this.def(name);
    if (d) {
      if (d.params.length) throw new TlaError(`${name} needs arguments`);
      return this.value(d.ast, {}, ctx);
    }
    throw new TlaError(`unknown name ${name}`);
  }

  call(e, env, ctx) {
    if (e.name === "Assert") {
      const ok = this.bool(e.args[0], env, ctx);
      if (!ok) throw new AssertFail(String(this.value(e.args[1], env, ctx)));
      return true;
    }
    const d = this.def(e.name);
    if (!d) throw new TlaError(`unknown operator ${e.name}`);
    const sub = {};
    d.params.forEach((p, i) => (sub[p] = this.value(e.args[i], env, ctx)));
    return this.value(d.ast, sub, ctx);
  }

  binary(e, env, ctx) {
    const l = this.value(e.l, env, ctx);
    const r = this.value(e.r, env, ctx);
    switch (e.op) {
      case "=":
        return eq(l, r);
      case "#":
        return !eq(l, r);
      case "<":
        return asInt(l) < asInt(r);
      case ">":
        return asInt(l) > asInt(r);
      case "<=":
        return asInt(l) <= asInt(r);
      case ">=":
        return asInt(l) >= asInt(r);
      case "+":
        return checkSafe(asInt(l) + asInt(r));
      case "-":
        return checkSafe(asInt(l) - asInt(r));
      case "*":
        return checkSafe(asInt(l) * asInt(r));
      case "\\div": {
        if (asInt(r) === 0) throw new TlaError("division by zero");
        return Math.floor(l / r);
      }
      case "%": {
        if (asInt(r) <= 0) throw new TlaError("% needs a positive divisor");
        return ((asInt(l) % r) + r) % r;
      }
      case "..": {
        const items = [];
        for (let i = asInt(l); i <= asInt(r); i++) items.push(i);
        return new TSet(items);
      }
      case "\\cup": {
        const items = [...setItems(l)];
        for (const x of setItems(r)) if (!items.some((y) => eq(x, y))) items.push(x);
        return new TSet(items);
      }
      case "\\in":
        return setItems(r).some((x) => eq(x, l));
    }
    throw new TlaError(`unknown operator ${e.op}`);
  }

  /** Calls f(env') for each binding of `bs`; stops when f returns true. */
  bindAll(bs, env, ctx, f, i = 0) {
    if (i === bs.length) return f(env);
    for (const x of setItems(this.value(bs[i].set, env, ctx))) {
      const sub = Object.create(env);
      sub[bs[i].name] = x;
      if (this.bindAll(bs, sub, ctx, f, i + 1)) return true;
    }
    return false;
  }

  // An action: calls k(next) for each way `e` can be true, where `next`
  // holds the values given so far to the primed variables (or, for Init,
  // to the variables).
  act(e, env, ctx, k) {
    switch (e.k) {
      case "lit":
        if (e.v === true) k(ctx.next);
        return;
      case "and": {
        const step = (i, next) => {
          if (i === e.items.length) return k(next);
          this.act(e.items[i], env, { ...ctx, next }, (n2) => step(i + 1, n2));
        };
        return step(0, ctx.next);
      }
      case "or":
        for (const x of e.items) this.act(x, env, ctx, k);
        return;
      case "unchanged": {
        // UNCHANGED vars (or one variable): keep each variable as it was.
        const names = e.e.k === "id" && e.e.name === "vars" ? this.vars : e.e.k === "id" ? [e.e.name] : null;
        if (!names) break;
        const next = ctx.next.slice();
        for (const n of names) {
          const i = this.varIndex.get(n);
          if (next[i] === undefined) next[i] = ctx.state[i];
          else if (!eq(next[i], ctx.state[i])) return;
        }
        return k(next);
      }
      case "exists":
        this.bindAll(e.bs, env, ctx, (sub) => {
          this.act(e.body, sub, ctx, k);
          return false;
        });
        return;
      case "if":
        return this.act(this.bool(e.c, env, ctx) ? e.a : e.b, env, ctx, k);
      case "case": {
        for (const [c, v] of e.arms) if (this.bool(c, env, ctx)) return this.act(v, env, ctx, k);
        if (e.other) return this.act(e.other, env, ctx, k);
        throw new TlaError("no CASE arm applies");
      }
      case "id":
      case "call": {
        if (e.name !== "Assert" && !(e.k === "id" && (e.name in env || this.varIndex.has(e.name)))) {
          const d = this.def(e.name);
          if (d) {
            const sub = {};
            if (e.k === "call") d.params.forEach((p, i) => (sub[p] = this.value(e.args[i], env, ctx)));
            return this.act(d.ast, sub, ctx, k);
          }
        }
        break;
      }
      case "bin": {
        if (e.op !== "=") break;
        const target = ctx.init ? (e.l.k === "id" ? e.l.name : null) : e.l.k === "prime" && e.l.e.k === "id" ? e.l.e.name : null;
        const vi = target !== null && !(target in env) ? this.varIndex.get(target) : undefined;
        if (vi !== undefined && ctx.next[vi] === undefined) {
          const v = this.value(e.r, env, ctx);
          const next = ctx.next.slice();
          next[vi] = v;
          return k(next);
        }
        break;
      }
    }
    if (this.bool(e, env, ctx)) k(ctx.next);
  }
}

function update(v, path, val) {
  if (path.length === 0) return val;
  const [p, ...rest] = path;
  if (p.field !== undefined) {
    if (!(v instanceof Rec)) throw new TlaError("EXCEPT .field on a value that is not a record");
    const i = v.keys.indexOf(p.field);
    if (i < 0) throw new TlaError(`record has no field ${p.field}`);
    const vals = v.vals.slice();
    vals[i] = update(vals[i], rest, val);
    return new Rec(v.keys, vals);
  }
  if (!(v instanceof Fn)) throw new TlaError("EXCEPT [i] on a value that is not a function");
  const i = asInt(p.index) - v.lo;
  if (i < 0 || i >= v.items.length) return v; // TLC leaves it unchanged
  const items = v.items.slice();
  items[i] = update(items[i], rest, val);
  return new Fn(v.lo, items);
}

// ------------------------------------------------------------------ checking

/**
 * Checks the TLA+ module `tla` with config `cfg`. Returns
 * { verdict: "pass" | "invariant" | "panic" | "property" | "incomplete",
 *   name, message, trace: [{ label, values: [string] }], loop, distinct,
 *   generated, depth, vars }.
 */
export function check(tla, cfg, { maxStates = 200_000, graphLimit = 500, onProgress } = {}) {
  const m = new Model(tla, cfg);
  const nv = m.vars.length;

  // The action instances: `Next` is FALSE \/ A \/ (\E x \in D: B(x)) ...
  const instances = [];
  const nextDef = m.def("Next");
  const disjuncts = nextDef.ast.k === "or" ? nextDef.ast.items : [nextDef.ast];
  for (const d of disjuncts) {
    if (d.k === "lit" && d.v === false) continue;
    if (d.k === "id") {
      instances.push({ name: d.name, args: [], label: `${d.name}()` });
    } else if (d.k === "exists" && d.body.k === "call") {
      m.bindAll(d.bs, {}, { state: [] }, (env) => {
        const args = d.body.args.map((a) => m.value(a, env, { state: [] }));
        instances.push({ name: d.body.name, args, label: `${d.body.name}(${args.map((a) => formatValue(a)).join(", ")})` });
        return false;
      });
    } else throw new TlaError("can't read Next");
  }

  // Fairness, from Spec: WF_vars(A) or SF_vars(A), for every argument list.
  const fair = new Map();
  const spec = m.defs.get("Spec");
  if (spec) for (const f of spec.text.matchAll(/(WF|SF)_vars\(([A-Za-z_]\w*)/g)) fair.set(f[2], f[1]);
  const fairness = instances.map((inst) => fair.get(inst.name) ?? null);

  const states = []; // values per state
  const keys = new Map();
  const parent = [];
  const via = []; // instance index that made the state, -1 for initial
  const depthOf = [];
  const edges = m.cfg.properties.length ? [] : null;
  // The state graph for the statechart, while it stays small.
  let graphEdges = [];
  let generated = 0;
  const cut = [];
  let cutCount = 0;

  const keyOfState = (s) => s.map(keyOf).join("|");
  const evalRule = (name, s) => m.bool(m.def(name).ast, {}, { state: s });

  const trace = (id) => {
    const ids = [];
    for (let i = id; i >= 0; i = parent[i]) ids.push(i);
    ids.reverse();
    return ids.map((sid, n) => ({
      label: via[sid] < 0 ? "Initial predicate" : instances[via[sid]].label,
      values: states[sid].map((v, j) => formatValue(v, n > 0 ? states[ids[n - 1]][j] : undefined)),
      id: sid,
    }));
  };
  const result = (r) => {
    let depth = 0;
    for (const d of depthOf) if (d > depth) depth = d;
    // Like TLC, states outside the constraints are not counted.
    const graph = graphEdges && states.length <= graphLimit
      ? {
          nodes: states.map((s, id) => ({ id, depth: depthOf[id], initial: via[id] < 0, cut: cut[id], values: s.map((v) => formatValue(v)) })),
          edges: graphEdges.map(([from, to, ii]) => ({ from, to, label: instances[ii].label })),
        }
      : null;
    return { vars: m.vars, distinct: states.length - cutCount, generated, depth: depth + 1, graph, graphLimit, ...r };
  };

  const fail = (verdict, id, extra) => {
    const t = trace(id);
    return result({ verdict, trace: t, ...extra });
  };

  // Returns a failure result, or null.
  const addState = (s, from, inst) => {
    const k = keyOfState(s);
    if (keys.has(k)) return { id: keys.get(k), isNew: false };
    const id = states.length;
    keys.set(k, id);
    states.push(s);
    parent.push(from);
    via.push(inst);
    depthOf.push(from < 0 ? 0 : depthOf[from] + 1);
    if (edges) edges.push([]);
    for (const name of m.cfg.invariants) {
      let ok;
      try {
        ok = evalRule(name, s);
      } catch (err) {
        if (err instanceof AssertFail) return { failure: fail("panic", id, { message: err.msg, name: "" }) };
        throw err;
      }
      if (!ok) return { failure: fail("invariant", id, { name }) };
    }
    const inside = m.cfg.constraints.every((c) => evalRule(c, s));
    cut.push(!inside);
    if (!inside) cutCount++;
    return { id, isNew: true };
  };


  // Initial states.
  const queue = [];
  const inits = [];
  try {
    m.act(m.def("Init").ast, {}, { state: [], next: new Array(nv).fill(undefined), init: true }, (s) => {
      if (s.some((v) => v === undefined)) throw new TlaError("Init doesn't give every variable a value");
      inits.push(s);
    });
  } catch (err) {
    if (err instanceof AssertFail) return result({ verdict: "panic", name: "", message: err.msg, trace: [], failedCall: "init" });
    throw err;
  }
  for (const s of inits) {
    generated++;
    const r = addState(s, -1, -1);
    if (r.failure) return r.failure;
    if (r.isNew) queue.push(r.id);
  }

  // Breadth-first search.
  let head = 0;
  while (head < queue.length) {
    const sid = queue[head++];
    if (cut[sid]) continue;
    const s = states[sid];
    for (let ii = 0; ii < instances.length; ii++) {
      const inst = instances[ii];
      const d = m.def(inst.name);
      const env = {};
      d.params.forEach((p, i) => (env[p] = inst.args[i]));
      const succ = [];
      try {
        m.act(d.ast, env, { state: s, next: new Array(nv).fill(undefined), init: false }, (n) => {
          if (n.some((v) => v === undefined)) throw new TlaError(`${inst.name} doesn't give every variable a value`);
          succ.push(n);
        });
      } catch (err) {
        if (err instanceof AssertFail) {
          return fail("panic", sid, { name: "", message: err.msg, failedCall: inst.label });
        }
        throw err;
      }
      for (const n of succ) {
        generated++;
        const r = addState(n, sid, ii);
        if (r.failure) return r.failure;
        if (edges) edges[sid].push([ii, r.id]);
        if (graphEdges && states.length <= graphLimit) graphEdges.push([sid, r.id, ii]);
        else graphEdges = null;
        if (r.isNew) {
          queue.push(r.id);
          if (states.length - cutCount >= maxStates) return result({ verdict: "incomplete", trace: [] });
        }
      }
    }
    if (onProgress && head % 2000 === 0) onProgress({ distinct: states.length, queue: queue.length - head });
  }

  // Temporal properties.
  for (const pname of m.cfg.properties) {
    const p = m.defs.get(pname);
    const r = checkProperty(m, p.text.trim(), { states, edges, parent, via, fairness, instances, inits: inits.map((s) => keys.get(keyOfState(s))), trace });
    if (r) return result({ verdict: "property", ...r });
  }
  return result({ verdict: "pass", trace: [] });
}

function checkProperty(m, text, g) {
  let kind;
  let P;
  let Q;
  let mm;
  if ((mm = text.match(/^<>\[\](\w+)$/))) [kind, P] = ["eventually_always", mm[1]];
  else if ((mm = text.match(/^\[\]<>(\w+)$/))) [kind, P] = ["always_eventually", mm[1]];
  else if ((mm = text.match(/^<>(\w+)$/))) [kind, P] = ["eventually", mm[1]];
  else if ((mm = text.match(/^(\w+)\s*~>\s*(\w+)$/))) [kind, P, Q] = ["leads_to", mm[1], mm[2]];
  else throw new TlaError(`can't check the property ${text}`);

  const n = g.states.length;
  const holds = (name) => {
    const d = m.def(name);
    return g.states.map((s) => m.bool(d.ast, {}, { state: s }));
  };
  const p = holds(P);
  const q = Q ? holds(Q) : null;
  const all = () => true;

  let sources;
  let region;
  let must = all;
  if (kind === "eventually") {
    sources = g.inits.filter((s) => !p[s]);
    region = (s) => !p[s];
  } else if (kind === "always_eventually") {
    sources = [...Array(n).keys()].filter((s) => !p[s]);
    region = (s) => !p[s];
  } else if (kind === "eventually_always") {
    sources = g.inits;
    region = all;
    must = (s) => !p[s];
  } else {
    sources = [...Array(n).keys()].filter((s) => p[s] && !q[s]);
    region = (s) => !q[s];
  }
  const lasso = findLasso(g, sources, region, must);
  if (!lasso) return null;
  const name = kind === "leads_to" ? `${P} ~> ${Q}` : P;
  // The search tree's path to the source, the path inside the region to
  // the cycle, then the cycle.
  const steps = g.trace(lasso.source).map((x) => [x.id, g.via[x.id]]);
  for (let i = 1; i < lasso.path.length; i++) steps.push([lasso.path[i], lasso.pathVia[i]]);
  for (const [via, id] of lasso.cycle) steps.push([id, via]);
  let loop;
  if (lasso.stutter) loop = { stutter: true };
  else {
    // The last step returns to a state already shown: print it as a loop.
    const [back, backVia] = steps.pop();
    loop = { to: steps.findIndex(([id]) => id === back) + 1, label: g.instances[backVia].label };
  }
  const trace = steps.map(([id, via], i) => ({
    id,
    label: via < 0 ? "Initial predicate" : g.instances[via].label,
    values: g.states[id].map((v, j) => formatValue(v, i > 0 ? g.states[steps[i - 1][0]][j] : undefined)),
  }));
  return { name, kind, trace, loop };
}

// Looks for a fair behavior that starts at a source, stays in `region`, and
// ends in a fair cycle (or in stuttering) through a state where `must`.
function findLasso(g, sources, region, must) {
  const n = g.states.length;
  const enabled = g.edges.map((es) => new Set(es.map(([a]) => a)));
  const fairOk = (inst) => g.fairness[inst] !== null;

  // Multi-source BFS inside the region.
  const dist = new Array(n).fill(-1);
  const prev = new Array(n).fill(-1);
  const prevVia = new Array(n).fill(-1);
  const src = new Array(n).fill(-1);
  const q = [];
  for (const s of sources) {
    if (!region(s) || dist[s] >= 0) continue;
    dist[s] = 0;
    src[s] = s;
    q.push(s);
  }
  for (let h = 0; h < q.length; h++) {
    const s = q[h];
    for (const [a, t] of g.edges[s]) {
      if (!region(t) || dist[t] >= 0) continue;
      dist[t] = dist[s] + 1;
      prev[t] = s;
      prevVia[t] = a;
      src[t] = src[s];
      q.push(t);
    }
  }
  const inV = (s) => dist[s] >= 0;

  // Candidate ends: stuttering states and fair strongly connected parts.
  let best = null;
  const consider = (entry, cycle, stutter) => {
    if (!best || dist[entry] < dist[best.entry]) best = { entry, cycle, stutter };
  };
  for (const s of q) {
    if (!must(s)) continue;
    // Stuttering forever at s is fair if no fair action is enabled at s.
    if (![...enabled[s]].some(fairOk)) consider(s, [], true);
  }
  const fairComponents = (nodes) => {
    for (const comp of scc(nodes, g.edges)) {
      if (comp.length < 2) continue;
      const set = new Set(comp);
      const taken = new Set();
      for (const s of comp) for (const [a, t] of g.edges[s]) if (set.has(t)) taken.add(a);
      let ok = true;
      const removeFor = [];
      for (let a = 0; a < g.fairness.length && ok; a++) {
        if (!g.fairness[a] || taken.has(a)) continue;
        const enabledAt = comp.filter((s) => enabled[s].has(a));
        if (enabledAt.length === 0) continue;
        if (g.fairness[a] === "WF") {
          if (enabledAt.length === comp.length) ok = false;
        } else removeFor.push(...enabledAt);
      }
      if (!ok) continue;
      if (removeFor.length) {
        const drop = new Set(removeFor);
        fairComponents(comp.filter((s) => !drop.has(s)));
        continue;
      }
      if (!comp.some(must)) continue;
      const entry = comp.reduce((a, b) => (dist[a] <= dist[b] ? a : b));
      consider(entry, cycleThrough(entry, set, taken, g), false);
    }
  };
  fairComponents(q.filter(inV));
  if (!best) return null;

  const path = [];
  const pathVia = [];
  for (let s = best.entry; s >= 0; s = prev[s]) {
    path.push(s);
    pathVia.push(prevVia[s]);
  }
  path.reverse();
  pathVia.reverse();
  return { source: src[best.entry], path, pathVia, cycle: best.cycle, stutter: best.stutter };
}

// A closed walk from `start` inside `set` that visits every state of it and
// takes one edge of each action taken inside it. Returns [[via, state]...]
// ending back at `start`.
function cycleThrough(start, set, taken, g) {
  const walk = [];
  let at = start;
  const go = (target) => {
    // BFS from `at` to `target` inside the set.
    if (at === target && walk.length > 0) return;
    const prev = new Map([[at, null]]);
    const q = [at];
    let found = at === target ? at : -1;
    for (let h = 0; h < q.length && found < 0; h++) {
      for (const [a, t] of g.edges[q[h]]) {
        if (!set.has(t) || prev.has(t)) continue;
        prev.set(t, [q[h], a]);
        if (t === target) {
          found = t;
          break;
        }
        q.push(t);
      }
    }
    const steps = [];
    for (let s = target; prev.get(s); s = prev.get(s)[0]) steps.push([prev.get(s)[1], s]);
    walk.push(...steps.reverse());
    at = target;
  };
  for (const a of taken) {
    if (!g.fairness[a]) continue;
    for (const s of set) {
      const e = g.edges[s].find(([b, t]) => b === a && set.has(t));
      if (e) {
        go(s);
        walk.push([a, e[1]]);
        at = e[1];
        break;
      }
    }
  }
  for (const s of set) go(s);
  // Close the loop.
  if (at !== start || walk.length === 0) {
    const save = at;
    at = save;
    const prev = new Map([[at, null]]);
    const q = [at];
    let done = false;
    for (let h = 0; h < q.length && !done; h++) {
      for (const [a, t] of g.edges[q[h]]) {
        if (!set.has(t)) continue;
        if (t === start) {
          prev.set("end", [q[h], a]);
          done = true;
          break;
        }
        if (prev.has(t)) continue;
        prev.set(t, [q[h], a]);
        q.push(t);
      }
    }
    const steps = [];
    let cur = prev.get("end");
    steps.push([cur[1], start]);
    for (let s = cur[0]; prev.get(s); s = prev.get(s)[0]) steps.push([prev.get(s)[1], s]);
    walk.push(...steps.reverse());
  }
  return walk;
}

// Tarjan's strongly connected components of the subgraph on `nodes`.
function scc(nodes, edges) {
  const inSet = new Set(nodes);
  const index = new Map();
  const low = new Map();
  const onStack = new Set();
  const stack = [];
  const out = [];
  let counter = 0;
  for (const root of nodes) {
    if (index.has(root)) continue;
    // Iterative DFS.
    const work = [[root, 0]];
    index.set(root, counter);
    low.set(root, counter++);
    stack.push(root);
    onStack.add(root);
    while (work.length) {
      const frame = work[work.length - 1];
      const [v, i] = frame;
      const es = edges[v];
      if (i < es.length) {
        frame[1]++;
        const w = es[i][1];
        if (!inSet.has(w)) continue;
        if (!index.has(w)) {
          index.set(w, counter);
          low.set(w, counter++);
          stack.push(w);
          onStack.add(w);
          work.push([w, 0]);
        } else if (onStack.has(w)) low.set(v, Math.min(low.get(v), index.get(w)));
      } else {
        work.pop();
        if (work.length) {
          const u = work[work.length - 1][0];
          low.set(u, Math.min(low.get(u), low.get(v)));
        }
        if (low.get(v) === index.get(v)) {
          const comp = [];
          let w;
          do {
            w = stack.pop();
            onStack.delete(w);
            comp.push(w);
          } while (w !== v);
          out.push(comp);
        }
      }
    }
  }
  return out;
}
