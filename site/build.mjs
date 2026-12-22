// Builds the tla-zig website into dist/: the home page, one page per file in
// docs/, and llms.txt. No framework: markdown goes through `marked`, code is
// highlighted here, and every link is relative so the site works under any
// path (GitHub Pages serves it at /tla-zig/).
//
// The site is in English at / and in Vietnamese at /vi/. The Vietnamese pages
// in docs/vi/ hold only the prose: `[[code]]` on its own line takes the next
// code block of the English page, and headings take the English anchors, so
// examples and links can't drift apart. The build fails when a translation
// has a different number of code blocks or headings.
import { Marked } from "marked";
import fs from "node:fs";
import path from "node:path";
import { esc, highlight } from "./assets/highlight.js";
import { words } from "./playground/words.js";
import { ui } from "./ui.mjs";

const root = path.dirname(new URL(import.meta.url).pathname);
const out = path.join(root, "dist");
const repo = "https://github.com/hunghg255/tla-zig";
const site = "https://hunghg255.github.io/tla-zig/";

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

// ---------------------------------------------------------------- markdown

const slugify = (s) =>
  s
    .toLowerCase()
    .replace(/<[^>]+>/g, "")
    .replace(/&[a-z]+;/g, "")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "");

// `prefix` leads to the home page of the page's language, `base` to the root
// of the site. `ids` are the heading anchors to use, in order.
function render(md, { prefix, base, lang: locale, ids }) {
  const t = ui[locale];
  const headings = [];
  const allIds = [];
  const renderer = {
    code({ text, lang }) {
      const label = lang === "zig" ? "Zig" : lang === "shell" ? "Shell" : lang === "tla" ? "TLA+" : t.output;
      return `<figure class="code" data-lang="${label}"><button class="copy" type="button" aria-label="${t.copyCode}">${t.copy}</button><pre><code>${highlight(text, lang)}</code></pre></figure>\n`;
    },
    heading({ tokens, depth }) {
      const inner = this.parser.parseInline(tokens);
      const id = ids ? ids[allIds.length] : slugify(inner);
      allIds.push(id);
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
      } else if (h.startsWith("page:")) {
        // `page:path` links to a page outside the docs, in the same language.
        h = prefix + h.slice(5);
      } else if (h.startsWith("site:")) {
        // `site:path` links to a page that has no translation.
        h = base + h.slice(5);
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
  const html = m.parse(md);
  if (ids && ids.length !== allIds.length) throw new Error(`the translation has ${allIds.length} headings, the English page ${ids.length}`);
  return { html, headings, ids: allIds };
}

const codeBlock = /^```[\s\S]*?^```$/gm;

function readDoc(slug, lang) {
  const file = lang === "en" ? `${slug}.md` : `${lang}/${slug}.md`;
  const src = fs.readFileSync(path.join(root, "docs", file), "utf8");
  const fm = src.match(/^---\n([\s\S]*?)\n---\n/);
  if (!fm) throw new Error(`${file} needs front matter`);
  const meta = Object.fromEntries(
    fm[1].split("\n").map((l) => {
      const i = l.indexOf(":");
      return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
    }),
  );
  return { slug, file, ...meta, body: src.slice(fm[0].length) };
}

// The Markdown copies are read on their own, so their links are full URLs.
const absoluteLinks = (md, dir) =>
  md
    .replace(/\]\(doc:([\w-]+)(#[\w-]+)?\)/g, (_, slug, hash = "") => `](${site}${dir}docs/${slug}/${hash})`)
    .replaceAll("](page:", `](${site}${dir}`)
    .replaceAll("](site:", `](${site}`)
    .replace(/\]\(repo:([^)]*)\)/g, (_, p) => `](${repo}/${p.endsWith("/") ? "tree" : "blob"}/HEAD/${p})`);

// Fills the `[[code]]` lines of a translation with the English code blocks.
function fillCode(doc, english) {
  const blocks = english.body.match(codeBlock) ?? [];
  let i = 0;
  const body = doc.body.replace(/^\[\[code\]\]$/gm, () => blocks[i++]);
  if (i !== blocks.length) throw new Error(`docs/${doc.file} has ${i} [[code]] lines, the English page ${blocks.length} code blocks`);
  return { ...doc, body };
}

// ---------------------------------------------------------------- layout

const themeScript = `<script>document.documentElement.dataset.theme=localStorage.getItem("tla-zig-theme")||(matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light")</script>`;

// `here` is the page's path within its language, or undefined when it has
// only an English version.
function head({ title, summary, base, lang = "en", here }) {
  const sans = lang === "vi" ? "Be+Vietnam+Pro:ital,wght@0,400;0,600;0,700;1,400" : "Atkinson+Hyperlegible+Next:ital,wght@0,400;0,600;0,750;1,400";
  const alternates =
    here === undefined
      ? ""
      : `
<link rel="alternate" hreflang="en" href="${site}${here}">
<link rel="alternate" hreflang="vi" href="${site}vi/${here}">
<link rel="alternate" hreflang="x-default" href="${site}${here}">`;
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(summary)}">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(summary)}">${alternates}
<link rel="icon" href="${base}assets/favicon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Atkinson+Hyperlegible+Mono:wght@400;600&family=${sans}&display=swap">
<link rel="stylesheet" href="${base}assets/site.css">
${themeScript}
</head>`;
}

const logo = (prefix) =>
  `<a class="brand" href="${prefix || "./"}"><svg viewBox="0 0 32 32" aria-hidden="true"><path d="M4 7h18L10 25h18" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linejoin="round"/><circle cx="4" cy="7" r="3" class="dot"/><circle cx="16" cy="16" r="3" class="dot"/><circle cx="28" cy="25" r="3" class="dot dot-bad"/></svg><span>tla-zig</span></a>`;

function topbar({ prefix, base, lang = "en", here }, current) {
  const t = ui[lang];
  const mark = (name) => (current === name ? ' aria-current="page"' : "");
  // The same page in the other language.
  const other = lang === "en" ? "vi" : "en";
  const swap =
    here === undefined
      ? ""
      : `<a class="lang" href="${base}${other === "vi" ? "vi/" : ""}${here}" hreflang="${other}" lang="${other}" title="${ui[other].name}"><span aria-hidden="true">${other.toUpperCase()}</span><span class="sr">${ui[other].name}</span></a>`;
  return `<header class="top">
  ${logo(prefix)}
  <nav class="top-nav" aria-label="${t.siteNav}">
    <a href="${prefix}docs/"${mark("docs")}>${t.docs}</a>
    <a href="${prefix}playground/"${mark("playground")}>Playground</a>
    <a class="nav-bugs" href="${prefix}docs/bugs-found/"${mark("bugs")}>${t.bugsFound}</a>
    <a class="nav-llms" href="${base}llms.txt">llms.txt</a>
    <a class="nav-github" href="${repo}" rel="noopener">GitHub</a>
    ${swap}
    <button class="theme" type="button" aria-label="${t.theme}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z" fill="currentColor"/></svg></button>
  </nav>
</header>`;
}

const footer = ({ base, lang = "en" }) => `<footer class="foot">
  <p>${ui[lang].footer}</p>
  <p class="foot-links"><a href="${repo}" rel="noopener">${ui[lang].source}</a> <a href="${base}llms.txt">${ui[lang].llms}</a></p>
</footer>
<script src="${base}assets/site.js"></script>`;

// Writes one docs page and returns its heading anchors.
function docPage(doc, i, docs, lang, ids) {
  const t = ui[lang];
  const isIndex = i === 0;
  const dir = lang === "en" ? "" : `${lang}/`;
  const prefix = "../../";
  const base = lang === "en" ? prefix : `../${prefix}`;
  const at = { prefix, base, lang, here: `docs/${doc.slug}/` };
  let rendered;
  try {
    rendered = render(doc.body, { ...at, ids });
  } catch (err) {
    throw new Error(`docs/${doc.file}: ${err.message}`);
  }
  const { html, headings } = rendered;
  const nav = groups
    .map(
      (g) =>
        `<div class="side-group"><p>${t.groups[g.title] ?? g.title}</p><ul>` +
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
  const pager = `<nav class="pager" aria-label="${t.pager}">${
    prev ? `<a class="prev" href="${prefix}docs/${prev.slug}/"><small>${t.previous}</small>${esc(prev.title)}</a>` : "<span></span>"
  }${next ? `<a class="next" href="${prefix}docs/${next.slug}/"><small>${t.next}</small>${esc(next.title)}</a>` : "<span></span>"}</nav>`;
  const toc =
    headings.length > 1
      ? `<aside class="toc" aria-label="${t.onThisPage}"><p>${t.onThisPage}</p><ul>${headings.map((h) => `<li><a href="#${h.id}">${h.text}</a></li>`).join("")}</ul></aside>`
      : "";
  const page = `${head({ title: `${doc.title} | ${t.docsTitle}`, summary: doc.summary, ...at })}
<body class="docs">
<a class="skip" href="#main">${t.skip}</a>
${topbar(at, doc.slug === "bugs-found" ? "bugs" : "docs")}
<div class="docs-shell">
  <button class="side-toggle" type="button" aria-expanded="false" aria-controls="side">${t.menu}</button>
  <nav class="side" id="side" aria-label="${t.docs}">${nav}</nav>
  <main id="main" class="article">
    <h1>${esc(doc.title)}</h1>
    <p class="lede">${esc(doc.summary)}</p>
    ${html}
    <p class="edit"><a href="${repo}/blob/HEAD/site/docs/${doc.file}" rel="noopener">${t.edit}</a> <a href="${prefix}docs/${doc.slug}.md">Markdown</a></p>
    ${pager}
  </main>
  ${toc}
</div>
${footer(at)}
</body>
</html>
`;
  write(`${dir}docs/${doc.slug}/index.html`, page);
  write(`${dir}docs/${doc.slug}.md`, `# ${doc.title}\n\n${doc.summary}\n\n${absoluteLinks(doc.body, dir)}`);
  if (isIndex) write(`${dir}docs/index.html`, page.replaceAll('href="../../', 'href="../').replaceAll('src="../../', 'src="../'));
  return rendered.ids;
}

function write(rel, content) {
  const p = path.join(out, rel);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, content);
}

// ---------------------------------------------------------------- build

fs.rmSync(out, { recursive: true, force: true });
const docs = slugs.map((s) => readDoc(s, "en"));
const docsVi = slugs.map((s, i) => fillCode(readDoc(s, "vi"), docs[i]));
const anchors = docs.map((d, i) => docPage(d, i, docs, "en"));
docsVi.forEach((d, i) => docPage(d, i, docsVi, "vi", anchors[i]));

// The home pages. `<!-- shared:x -->` parts of the English page (code, the
// example trace) are reused by `<!-- use:x -->` in the Vietnamese one.
const homeEn = fs.readFileSync(path.join(root, "home.html"), "utf8");
const shared = Object.fromEntries([...homeEn.matchAll(/<!-- shared:(\w+) -->([\s\S]*?)<!-- \/shared -->/g)].map((m) => [m[1], m[2]]));
const homeVi = fs.readFileSync(path.join(root, "home.vi.html"), "utf8").replace(/<!-- use:(\w+) -->/g, (_, name) => {
  if (!(name in shared)) throw new Error(`home.vi.html uses an unknown part ${name}`);
  return shared[name].replaceAll(">Copy</button>", `>${ui.vi.copy}</button>`).replaceAll('data-lang="Output"', `data-lang="${ui.vi.output}"`);
});
for (const [lang, source] of [["en", homeEn], ["vi", homeVi]]) {
  const t = ui[lang];
  const at = { prefix: "", base: lang === "en" ? "" : "../", lang, here: "" };
  const body = source.replace(/<!-- code:(\w+) -->([\s\S]*?)<!-- \/code -->/g, (_, codeLang, code) =>
    highlight(code.replace(/^\n/, "").replace(/\n$/, ""), codeLang),
  );
  write(
    `${lang === "en" ? "" : `${lang}/`}index.html`,
    `${head({ title: t.homeTitle, summary: t.homeSummary, ...at })}
<body class="home">
<a class="skip" href="#main">${t.skip}</a>
${topbar(at, "home")}
${body}
${footer(at)}
</body>
</html>
`,
  );
}

for (const f of fs.readdirSync(path.join(root, "assets"))) {
  fs.mkdirSync(path.join(out, "assets"), { recursive: true });
  fs.copyFileSync(path.join(root, "assets", f), path.join(out, "assets", f));
}
fs.copyFileSync(path.join(root, "..", "docs", "llms.txt"), path.join(out, "llms.txt"));
write(
  "404.html",
  `${head({ title: "Page not found | tla-zig", summary: "This page does not exist.", base: "/tla-zig/" })}
<body class="home">
${topbar({ prefix: "/tla-zig/", base: "/tla-zig/" }, "")}
<main id="main" class="missing"><h1>No page here</h1><p>The address may have changed. Start from the <a href="/tla-zig/docs/">docs</a> or the <a href="/tla-zig/">home page</a>.</p></main>
${footer({ base: "/tla-zig/" })}
</body>
</html>
`,
);
// The playground: the page, its scripts, the examples, and the translation
// built to WebAssembly (`zig build wasm`).
const examples = [
  ["tickets", "Race for the last ticket", "examples/tickets.zig"],
  ["bank", "Bank withdrawal", "examples/bank.zig"],
  ["lock", "Lock released by the wrong worker", "examples/lock.zig"],
  ["transfer", "Transfer without errdefer", "examples/transfer.zig"],
  ["job", "A job that never finishes", "examples/job.zig"],
  ["flap", "Message lost to a flapping server", "examples/flap.zig"],
  ["diehard", "DieHard water jugs", "tests/tlaplus/diehard.zig"],
  ["two_phase", "Two-phase commit (TLA+ example)", "tests/tlaplus/two_phase.zig"],
  ["philosophers", "Five dining philosophers (227,050 states)", "examples/philosophers.zig"],
].map(([id, title, file]) => ({ id, title, file: path.basename(file), source: fs.readFileSync(path.join(root, "..", file), "utf8") }));
const wasm = path.join(root, "..", "zig-out", "web", "tla-zig.wasm");
if (!fs.existsSync(wasm)) throw new Error("zig-out/web/tla-zig.wasm is missing: run `zig build wasm` in the repository first");
fs.copyFileSync(wasm, path.join(out, "tla-zig.wasm"));
for (const f of ["app.js", "checker.js", "statechart.js", "translate.js", "words.js", "worker.js"]) {
  fs.mkdirSync(path.join(out, "playground"), { recursive: true });
  fs.copyFileSync(path.join(root, "playground", f), path.join(out, "playground", f));
}
// One template for both languages: `{{key}}` is a text from ui.mjs or, when the
// page's script shows it too, from words.js. The scripts are shared.
const playground = fs.readFileSync(path.join(root, "playground.html"), "utf8");
for (const lang of ["en", "vi"]) {
  const t = ui[lang];
  const base = lang === "en" ? "../" : "../../";
  const at = { prefix: "../", base, lang, here: "playground/" };
  const body = playground.replace(/\{\{(\w+)\}\}/g, (_, key) => {
    const text = t.play[key] ?? words[lang][key];
    if (typeof text !== "string") throw new Error(`playground.html uses {{${key}}}, which has no ${lang} text`);
    return text;
  });
  const titled = examples.map((ex) => ({ ...ex, title: t.examples[ex.id] ?? ex.title }));
  write(
    `${lang === "en" ? "" : `${lang}/`}playground/index.html`,
    `${head({ title: t.play.title, summary: t.play.summary, ...at })}
<body class="playground">
<a class="skip" href="#main">${t.skip}</a>
${topbar(at, "playground")}
${body}
<script type="application/json" id="examples">${JSON.stringify(titled).replace(/</g, "\\u003c")}</script>
<script src="${base}assets/site.js"></script>
<script type="module" src="${base}playground/app.js"></script>
</body>
</html>
`,
  );
}

fs.writeFileSync(path.join(out, ".nojekyll"), "");
console.log(`Built ${docs.length} docs pages in 2 languages into ${path.relative(process.cwd(), out) || "."}`);
