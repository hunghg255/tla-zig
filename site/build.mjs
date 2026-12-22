// Builds the tla-zig website into dist/: the home page, one page per file in
// docs/, and llms.txt. No framework: markdown goes through `marked`, code is
// highlighted here, and every link is relative so the site works under any
// path (GitHub Pages serves it at /tla-zig/).
import { Marked } from "marked";
import fs from "node:fs";
import path from "node:path";

const root = path.dirname(new URL(import.meta.url).pathname);
const out = path.join(root, "dist");
const repo = "https://github.com/hunghg255/tla-zig";

const groups = [
  { title: "Start here", slugs: ["introduction", "installation", "quickstart"] },
  {
    title: "Writing models",
    slugs: ["state-and-actions", "values", "rules-and-panics", "concurrency", "temporal-properties", "real-code"],
  },
  { title: "Results", slugs: ["reading-a-failure", "engines", "tla-translation"] },
  { title: "Reference", slugs: ["cli", "library", "limits"] },
  { title: "Project", slugs: ["bugs-found", "how-it-works", "benchmarks", "contributing"] },
];
const slugs = groups.flatMap((g) => g.slugs);

// ---------------------------------------------------------------- highlight

const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

const zigKeywords = new Set(
  ("const var pub fn return if else switch while for break continue defer errdefer try catch orelse " +
    "and or struct enum union error comptime inline test unreachable undefined null true false " +
    "packed extern export noreturn anytype anyerror type void bool usingnamespace threadlocal")
    .split(" "),
);

function highlightZig(code) {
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
function highlightTrace(code) {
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

function highlightShell(code) {
  return code
    .split("\n")
    .map((l) => {
      const i = l.indexOf("#");
      if (i < 0) return esc(l);
      return esc(l.slice(0, i)) + `<span class="c">${esc(l.slice(i))}</span>`;
    })
    .join("\n");
}

function highlight(code, lang) {
  if (lang === "zig") return highlightZig(code);
  if (lang === "text" || lang === "trace") return highlightTrace(code);
  if (lang === "shell" || lang === "sh") return highlightShell(code);
  return esc(code);
}

// ---------------------------------------------------------------- markdown

const slugify = (s) =>
  s
    .toLowerCase()
    .replace(/<[^>]+>/g, "")
    .replace(/&[a-z]+;/g, "")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "");

function render(md, prefix) {
  const headings = [];
  const renderer = {
    code({ text, lang }) {
      const label = lang === "zig" ? "Zig" : lang === "shell" ? "Shell" : lang === "tla" ? "TLA+" : "Output";
      return `<figure class="code" data-lang="${label}"><button class="copy" type="button" aria-label="Copy code">Copy</button><pre><code>${highlight(text, lang)}</code></pre></figure>\n`;
    },
    heading({ tokens, depth }) {
      const inner = this.parser.parseInline(tokens);
      const id = slugify(inner);
      if (depth === 2) headings.push({ id, text: inner });
      return `<h${depth} id="${id}"><a class="anchor" href="#${id}">${inner}</a></h${depth}>\n`;
    },
    link({ href, title, tokens }) {
      const text = this.parser.parseInline(tokens);
      let h = href;
      // `doc:slug` and `doc:slug#anchor` link to another docs page.
      if (h.startsWith("doc:")) {
        const [slug, hash] = h.slice(4).split("#");
        if (!slugs.includes(slug)) throw new Error(`unknown doc link ${h}`);
        h = `${prefix}docs/${slug}/` + (hash ? `#${hash}` : "");
      } else if (h.startsWith("repo:")) {
        // `repo:path` links to a file (or, ending in `/`, a folder) on GitHub.
        const p = h.slice(5);
        h = `${repo}/${p.endsWith("/") ? "tree" : "blob"}/HEAD/${p}`;
      }
      const ext = /^https?:/.test(h) ? ' rel="noopener"' : "";
      return `<a href="${h}"${title ? ` title="${title}"` : ""}${ext}>${text}</a>`;
    },
    table(token) {
      const head = token.header.map((c) => `<th${c.align ? ` style="text-align:${c.align}"` : ""}>${this.parser.parseInline(c.tokens)}</th>`).join("");
      const rows = token.rows
        .map((r) => "<tr>" + r.map((c) => `<td${c.align ? ` style="text-align:${c.align}"` : ""}>${this.parser.parseInline(c.tokens)}</td>`).join("") + "</tr>")
        .join("\n");
      return `<div class="table"><table><thead><tr>${head}</tr></thead><tbody>${rows}</tbody></table></div>\n`;
    },
  };
  const m = new Marked({ renderer, gfm: true });
  return { html: m.parse(md), headings };
}

function readDoc(slug) {
  const src = fs.readFileSync(path.join(root, "docs", `${slug}.md`), "utf8");
  const fm = src.match(/^---\n([\s\S]*?)\n---\n/);
  if (!fm) throw new Error(`${slug}.md needs front matter`);
  const meta = Object.fromEntries(
    fm[1].split("\n").map((l) => {
      const i = l.indexOf(":");
      return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
    }),
  );
  return { slug, ...meta, body: src.slice(fm[0].length) };
}

// ---------------------------------------------------------------- layout

const themeScript = `<script>document.documentElement.dataset.theme=localStorage.getItem("tla-zig-theme")||(matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light")</script>`;

function head({ title, summary, prefix }) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(summary)}">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(summary)}">
<link rel="icon" href="${prefix}assets/favicon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Atkinson+Hyperlegible+Mono:wght@400;600&family=Atkinson+Hyperlegible+Next:ital,wght@0,400;0,600;0,750;1,400&display=swap">
<link rel="stylesheet" href="${prefix}assets/site.css">
${themeScript}
</head>`;
}

const logo = (prefix) =>
  `<a class="brand" href="${prefix}"><svg viewBox="0 0 32 32" aria-hidden="true"><path d="M4 7h18L10 25h18" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linejoin="round"/><circle cx="4" cy="7" r="3" class="dot"/><circle cx="16" cy="16" r="3" class="dot"/><circle cx="28" cy="25" r="3" class="dot dot-bad"/></svg><span>tla-zig</span></a>`;

function topbar(prefix, current) {
  return `<header class="top">
  ${logo(prefix)}
  <nav class="top-nav" aria-label="Site">
    <a href="${prefix}docs/"${current === "docs" ? ' aria-current="page"' : ""}>Docs</a>
    <a href="${prefix}docs/bugs-found/"${current === "bugs" ? ' aria-current="page"' : ""}>Bugs found</a>
    <a href="${prefix}llms.txt">llms.txt</a>
    <a href="${repo}" rel="noopener">GitHub</a>
    <button class="theme" type="button" aria-label="Switch between light and dark"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z" fill="currentColor"/></svg></button>
  </nav>
</header>`;
}

const footer = (prefix) => `<footer class="foot">
  <p>tla-zig is MIT licensed. It is the Zig counterpart of <a href="https://github.com/aidenybai/tla-ts" rel="noopener">TLA-ts</a> and <a href="https://github.com/theexperiencecompany/tla-py" rel="noopener">tla-py</a>, built on <a href="https://lamport.azurewebsites.net/tla/tla.html" rel="noopener">TLA+</a>.</p>
  <p class="foot-links"><a href="${repo}" rel="noopener">Source on GitHub</a> <a href="${prefix}llms.txt">llms.txt for coding agents</a></p>
</footer>
<script src="${prefix}assets/site.js"></script>`;

function docPage(doc, i, docs) {
  const isIndex = i === 0;
  const prefix = "../../";
  const { html, headings } = render(doc.body, prefix);
  const nav = groups
    .map(
      (g) =>
        `<div class="side-group"><p>${g.title}</p><ul>` +
        g.slugs
          .map((s) => {
            const d = docs.find((x) => x.slug === s);
            return `<li><a href="${prefix}docs/${s}/"${s === doc.slug ? ' aria-current="page"' : ""}>${esc(d.title)}</a></li>`;
          })
          .join("") +
        `</ul></div>`,
    )
    .join("");
  const prev = docs[i - 1];
  const next = docs[i + 1];
  const pager = `<nav class="pager" aria-label="Previous and next page">${
    prev ? `<a class="prev" href="${prefix}docs/${prev.slug}/"><small>Previous</small>${esc(prev.title)}</a>` : "<span></span>"
  }${next ? `<a class="next" href="${prefix}docs/${next.slug}/"><small>Next</small>${esc(next.title)}</a>` : "<span></span>"}</nav>`;
  const toc =
    headings.length > 1
      ? `<aside class="toc" aria-label="On this page"><p>On this page</p><ul>${headings.map((h) => `<li><a href="#${h.id}">${h.text}</a></li>`).join("")}</ul></aside>`
      : "";
  const page = `${head({ title: `${doc.title} | tla-zig docs`, summary: doc.summary, prefix })}
<body class="docs">
<a class="skip" href="#main">Skip to content</a>
${topbar(prefix, doc.slug === "bugs-found" ? "bugs" : "docs")}
<div class="docs-shell">
  <button class="side-toggle" type="button" aria-expanded="false" aria-controls="side">Menu</button>
  <nav class="side" id="side" aria-label="Docs">${nav}</nav>
  <main id="main" class="article">
    <h1>${esc(doc.title)}</h1>
    <p class="lede">${esc(doc.summary)}</p>
    ${html}
    <p class="edit"><a href="${repo}/blob/HEAD/site/docs/${doc.slug}.md" rel="noopener">Edit this page on GitHub</a> <a href="${prefix}docs/${doc.slug}.md">Markdown</a></p>
    ${pager}
  </main>
  ${toc}
</div>
${footer(prefix)}
</body>
</html>
`;
  write(`docs/${doc.slug}/index.html`, page);
  write(`docs/${doc.slug}.md`, `# ${doc.title}\n\n${doc.summary}\n\n${doc.body}`);
  if (isIndex) write("docs/index.html", page.replaceAll('href="../../', 'href="../').replaceAll('src="../../', 'src="../'));
}

function write(rel, content) {
  const p = path.join(out, rel);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, content);
}

// ---------------------------------------------------------------- build

fs.rmSync(out, { recursive: true, force: true });
const docs = slugs.map(readDoc);
docs.forEach((d, i) => docPage(d, i, docs));

const home = fs.readFileSync(path.join(root, "home.html"), "utf8");
const homeBody = home.replace(/<!-- code:(\w+) -->([\s\S]*?)<!-- \/code -->/g, (_, lang, code) =>
  highlight(code.replace(/^\n/, "").replace(/\n$/, ""), lang),
);
write(
  "index.html",
  `${head({ title: "tla-zig: find the bugs your Zig tests miss", summary: "Formal verification for Zig. tla-zig checks every order of calls to your code, with every value, and shows the shortest list of calls that breaks a rule or makes it panic.", prefix: "" })}
<body class="home">
<a class="skip" href="#main">Skip to content</a>
${topbar("", "home")}
${homeBody}
${footer("")}
</body>
</html>
`,
);

for (const f of fs.readdirSync(path.join(root, "assets"))) {
  fs.mkdirSync(path.join(out, "assets"), { recursive: true });
  fs.copyFileSync(path.join(root, "assets", f), path.join(out, "assets", f));
}
fs.copyFileSync(path.join(root, "..", "docs", "llms.txt"), path.join(out, "llms.txt"));
write(
  "404.html",
  `${head({ title: "Page not found | tla-zig", summary: "This page does not exist.", prefix: "/tla-zig/" })}
<body class="home">
${topbar("/tla-zig/", "")}
<main id="main" class="missing"><h1>No page here</h1><p>The address may have changed. Start from the <a href="/tla-zig/docs/">docs</a> or the <a href="/tla-zig/">home page</a>.</p></main>
${footer("/tla-zig/")}
</body>
</html>
`,
);
fs.writeFileSync(path.join(out, ".nojekyll"), "");
console.log(`Built ${docs.length} docs pages into ${path.relative(process.cwd(), out) || "."}`);
