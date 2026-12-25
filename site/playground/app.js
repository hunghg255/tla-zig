// The playground page: an editor, a Run button, and the result.
import { esc, highlightTla, highlightZig } from "../assets/highlight.js";
import { MARK_END, MARK_START } from "./checker.js";
import { renderStatechart } from "./statechart.js";
import { words } from "./words.js";

const t = words[document.documentElement.lang] ?? words.en;

const MAX_STATES = 300_000;
const examples = JSON.parse(document.getElementById("examples").textContent);

const $ = (id) => document.getElementById(id);
const code = $("code");
const view = $("view");
const gutter = $("gutter");
const runButton = $("run");
const picker = $("example");
const fileLabel = $("file-name");
const resultPanel = $("panel-result");
const tlaPanel = $("panel-tla");
const chartPanel = $("panel-chart");

// The statechart is drawn when its tab is first shown, at its real size.
let chartData = null;
let chart = null;

let fileName = "tickets.zig";
let badLine = 0;
let worker = null;
let running = false;

// ------------------------------------------------------------------ editor

function render() {
  const lines = highlightZig(code.value).split("\n");
  view.innerHTML = lines.map((l, i) => `<span class="ln${i + 1 === badLine ? " bad" : ""}">${l || " "}</span>`).join("\n") + "\n";
  gutter.innerHTML = lines.map((_, i) => `<span${i + 1 === badLine ? ' class="bad"' : ""}>${i + 1}</span>`).join("");
  syncScroll();
}

function syncScroll() {
  view.parentElement.scrollTop = code.scrollTop;
  view.parentElement.scrollLeft = code.scrollLeft;
  gutter.scrollTop = code.scrollTop;
}

function markLine(n) {
  badLine = n;
  render();
  if (n > 0) {
    const lineHeight = parseFloat(getComputedStyle(code).lineHeight);
    const top = (n - 1) * lineHeight;
    if (top < code.scrollTop || top > code.scrollTop + code.clientHeight - lineHeight * 2) {
      code.scrollTop = Math.max(0, top - code.clientHeight / 3);
    }
  }
}

code.addEventListener("input", () => {
  badLine = 0;
  render();
});
code.addEventListener("scroll", syncScroll);
code.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
    e.preventDefault();
    run();
  } else if (e.key === "Tab" && !e.shiftKey) {
    e.preventDefault();
    document.execCommand("insertText", false, "    ");
  }
});

// ------------------------------------------------------------------ examples and links

for (const ex of examples) {
  const o = document.createElement("option");
  o.value = ex.id;
  o.textContent = ex.title;
  picker.append(o);
}

function loadExample(id) {
  const ex = examples.find((x) => x.id === id) ?? examples[0];
  picker.value = ex.id;
  setSource(ex.source, ex.file);
}

function setSource(source, name) {
  fileName = name;
  fileLabel.textContent = name;
  code.value = source;
  badLine = 0;
  render();
  code.scrollTop = 0;
  resultPanel.innerHTML = `<p class="play-empty">${t.emptyResult}</p>`;
  setChart(null, `<p class="play-empty">${t.emptyChart}</p>`);
  tlaPanel.innerHTML = `<p class="play-empty">${t.emptyTla}</p>`;
}

picker.addEventListener("change", () => {
  history.replaceState(null, "", `#example=${picker.value}`);
  loadExample(picker.value);
});

async function pack(text) {
  const bytes = new TextEncoder().encode(text);
  let data = bytes;
  let tag = "r";
  if ("CompressionStream" in window) {
    const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("deflate-raw"));
    data = new Uint8Array(await new Response(stream).arrayBuffer());
    tag = "z";
  }
  let bin = "";
  for (const b of data) bin += String.fromCharCode(b);
  return tag + btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function unpack(s) {
  const bin = atob(s.slice(1).replace(/-/g, "+").replace(/_/g, "/"));
  const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
  if (s[0] === "z") {
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
    return new TextDecoder().decode(await new Response(stream).arrayBuffer());
  }
  return new TextDecoder().decode(bytes);
}

const sourceHash = async () => `#code=${await pack(code.value)}&file=${encodeURIComponent(fileName)}`;

// Switching language keeps the model, with any edits to it.
document.querySelector(".lang")?.addEventListener("click", async (e) => {
  if (e.ctrlKey || e.metaKey || e.shiftKey || e.altKey) return;
  e.preventDefault();
  const url = new URL(e.currentTarget.href);
  const ex = examples.find((x) => x.id === picker.value);
  url.hash = ex?.source === code.value ? `#example=${ex.id}` : await sourceHash();
  location.href = url.href;
});

$("share").addEventListener("click", async () => {
  const hash = await sourceHash();
  history.replaceState(null, "", hash);
  const button = $("share");
  try {
    await navigator.clipboard.writeText(location.href);
    button.textContent = t.shared;
  } catch {
    button.textContent = t.shareManual;
  }
  setTimeout(() => (button.textContent = t.share), 1800);
});

async function loadFromHash() {
  const params = new URLSearchParams(location.hash.slice(1));
  if (params.has("code")) {
    try {
      picker.value = "";
      setSource(await unpack(params.get("code")), params.get("file") || "model.zig");
      return;
    } catch {
      // A broken link: fall back to the first example.
    }
  }
  loadExample(params.get("example") ?? examples[0].id);
}

// ------------------------------------------------------------------ running

function stop() {
  worker?.terminate();
  worker = null;
  setRunning(false);
}

function setRunning(on) {
  running = on;
  runButton.textContent = on ? t.stop : t.run;
  runButton.classList.toggle("stop", on);
}

runButton.addEventListener("click", () => (running ? stop() : run()));

function run() {
  stop();
  markLine(0);
  setRunning(true);
  showTab("result");
  resultPanel.innerHTML = `<p class="play-status">${t.translating(esc(fileName))}</p>`;
  setChart(null, `<p class="play-status">${t.checking}</p>`);
  worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module" });
  const started = performance.now();
  let notes = "";
  worker.onmessage = ({ data }) => {
    switch (data.type) {
      case "translated":
        notes = skippedBlock(data.skipped) + maybeRulesBlock(data.maybeRules);
        tlaPanel.innerHTML = `<figure class="code" data-lang="TLA+"><pre><code>${highlightTla(data.tla)}</code></pre></figure><figure class="code" data-lang="${t.tlcConfig}"><pre><code>${esc(data.cfg)}</code></pre></figure>`;
        resultPanel.innerHTML = `<p class="play-status">${t.checking}</p>`;
        break;
      case "progress":
        resultPanel.innerHTML = `<p class="play-status">${t.progress(n(data.distinct), n(data.queue))}</p>`;
        break;
      case "unsupported":
        stop();
        setChart(null, `<p class="play-empty">${t.noGraphFile}</p>`);
        showUnsupported(data);
        break;
      case "crash":
        stop();
        setChart(null, `<p class="play-empty">${t.noGraphStopped}</p>`);
        resultPanel.innerHTML = verdictBlock("bad", t.crashTitle, `<p>${esc(data.message)}</p><p>${t.crashHint(esc(fileName))}</p>`);
        break;
      case "result":
        stop();
        showResult(data.result, performance.now() - started);
        resultPanel.querySelector(".verdict").insertAdjacentHTML("afterend", notes);
        prepareChart(data.result);
        break;
    }
  };
  worker.onerror = (e) => {
    stop();
    resultPanel.innerHTML = verdictBlock("bad", t.workerTitle, `<p>${esc(e.message || t.workerFailed)}</p>`);
  };
  worker.postMessage({ fileName, source: code.value, maxStates: MAX_STATES });
}

// ------------------------------------------------------------------ results

const n = (x) => x.toLocaleString(t.locale);

function verdictBlock(tone, title, body) {
  return `<div class="verdict ${tone}"><h2>${title}</h2>${body}</div>`;
}

/** The public functions whose arguments can't be listed, so never ran. */
function skippedBlock(list) {
  if (!list.length) return "";
  const items = list.map((s) => `<li><code>${esc(s.name)}</code>${t.atLine(s.line)}: ${t.skippedWhy[s.why]}</li>`).join("");
  return verdictBlock("warn", t.skippedTitle(list.length), `<ul>${items}</ul><p>${t.skippedHint}</p>`);
}

/** Actions that only read and return `bool`: maybe meant as rules. */
function maybeRulesBlock(list) {
  if (!list.length) return "";
  const items = list.map((s) => `<li><code>${esc(s.name)}</code>${t.atLine(s.line)}</li>`).join("");
  return verdictBlock("warn", t.maybeRulesTitle, `<ul>${items}</ul><p>${t.maybeRulesHint}</p>`);
}

function showUnsupported(d) {
  if (d.line) markLine(d.line);
  const message = esc(d.message.replace(/; check this file with --engine native$/, "")) + (d.line ? t.atLine(d.line) : "");
  const title = { parse: t.parseTitle, model: t.modelTitle }[d.stage] ?? t.translateTitle;
  const hint = d.stage === "parse" || d.stage === "model" ? "" : `<p>${t.translateHint(esc(fileName))}</p>`;
  resultPanel.innerHTML = verdictBlock("bad", title, `<p>${message}.</p>${hint}`);
}

function lineOf(message) {
  const m = message.match(/\(([^()]+\.zig):(\d+)\)$/);
  return m ? { text: message.slice(0, m.index).trim(), line: Number(m[2]) } : { text: message, line: 0 };
}

function ruleLine(name) {
  const lines = code.value.split("\n");
  const i = lines.findIndex((l) => new RegExp(`\\bfn\\s+${name}\\s*\\(`).test(l));
  return i + 1;
}

function marked(s) {
  return esc(s).replaceAll(MARK_START, "<mark>").replaceAll(MARK_END, "</mark>");
}

function traceHtml(r, last) {
  const items = r.trace.map(
    (st, i) => `<li><p class="step"><button type="button" class="step-n" data-state="${st.id}" title="${t.showInChart}">${t.state(i + 1)}</button> ${st.label === "Initial predicate" ? `<strong>${t.initial}</strong>` : `<span class="call">${esc(st.label)}</span>`}</p>
      <dl>${r.vars.map((v, j) => `<div><dt>${esc(v)}</dt><dd>${marked(st.values[j])}</dd></div>`).join("")}</dl></li>`,
  );
  if (last) items.push(last);
  return `<ol class="play-trace">${items.join("")}</ol>`;
}

function stats(r, ms) {
  const time = ms < 1000 ? `${n(Math.max(1, Math.round(ms)))} ms` : `${(ms / 1000).toLocaleString(t.locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })} s`;
  return `<p class="play-stats">${t.stats(r, n, time)}</p>`;
}

function showResult(r, ms) {
  const steps = Math.max(0, (r.trace?.length ?? 0) - 1);
  let verdict;
  let trace = "";
  switch (r.verdict) {
    case "pass":
      verdict = verdictBlock("good", t.passTitle, `<p>${t.passBody}</p>`);
      break;
    case "incomplete":
      verdict = verdictBlock("warn", t.incompleteTitle(n(MAX_STATES)), `<p>${t.incompleteBody(esc(fileName))}</p>`);
      break;
    case "invariant":
      markLine(ruleLine(r.name));
      verdict = verdictBlock("bad", t.invariantTitle(esc(r.name)), `<p>${t.invariantBody(n(steps), steps)}</p>`);
      trace = traceHtml(r);
      break;
    case "panic": {
      const { text, line } = lineOf(r.message);
      if (line) markLine(line);
      // Not the code's fault: the translation stops at some depth.
      if (r.message.startsWith("tla-zig: this ")) {
        verdict = verdictBlock("warn", t.limitTitle, `<p>${t.limitBody(line, esc(fileName))}</p>`);
        break;
      }
      const call = r.failedCall ? esc(r.failedCall) : "";
      verdict = verdictBlock("bad", t.panicTitle(call, esc(text)), `<p>${t.panicBody(line, n(steps), steps)}</p>`);
      trace = traceHtml(
        r,
        call && `<li class="bad"><p class="step"><span class="step-n">${t.state(r.trace.length + 1)}</span> <span class="call">${call}</span> ${t.panics(esc(text), line)}</p></li>`,
      );
      break;
    }
    case "property":
      verdict = verdictBlock("bad", t.propertyTitle(esc(r.name), r.kind), `<p>${t.propertyBody}</p>`);
      trace = traceHtml(
        r,
        r.loop.stutter
          ? `<li class="loop"><p class="step"><span class="step-n">${t.then}</span> ${t.stutter}</p></li>`
          : `<li class="loop"><p class="step"><span class="step-n">${t.backTo(r.loop.to)}</span> <span class="call">${esc(r.loop.label)}</span>, ${t.forever}</p></li>`,
      );
      break;
  }
  resultPanel.innerHTML = verdict + trace + stats(r, ms);
}

// ------------------------------------------------------------------ statechart

function setChart(data, html) {
  chartData = data;
  chart = null;
  if (html !== undefined) chartPanel.innerHTML = html;
  if (data && !chartPanel.hidden) drawChart();
}

function prepareChart(r) {
  if (!r.graph) {
    setChart(
      null,
      r.verdict === "incomplete" || r.distinct > r.graphLimit
        ? `<p class="play-empty">${t.graphTooBig(n(r.graphLimit), n(r.distinct))}</p>`
        : `<p class="play-empty">${t.noGraph}</p>`,
    );
    return;
  }
  const path = r.trace.map((st) => st.id);
  const data = { graph: r.graph, vars: r.vars, path, pathLabels: r.trace.map((st) => st.label) };
  if (r.verdict === "invariant") data.badState = path[path.length - 1];
  if (r.verdict === "panic" && path.length && r.failedCall) {
    data.bad = { from: path[path.length - 1], label: r.failedCall, text: `${r.failedCall} ${t.panics(lineOf(r.message).text)}` };
  }
  if (r.verdict === "property" && !r.loop.stutter) {
    data.loop = { from: path[path.length - 1], to: path[r.loop.to - 1], label: r.loop.label };
  }
  setChart(data, "");
}

function drawChart() {
  if (!chartData || chart) return;
  chart = renderStatechart(chartPanel, { ...chartData, words: t });
}

resultPanel.addEventListener("click", (e) => {
  const b = e.target.closest("[data-state]");
  if (!b || !chartData) return;
  showTab("chart");
  chart?.focus(Number(b.dataset.state));
});

// ------------------------------------------------------------------ tabs

const TABS = ["result", "chart", "tla", "help"];
function showTab(name) {
  for (const tab of TABS) {
    $(`tab-${tab}`).setAttribute("aria-selected", String(tab === name));
    $(`panel-${tab}`).hidden = tab !== name;
  }
  if (name === "chart") drawChart();
}
for (const tab of TABS) $(`tab-${tab}`).addEventListener("click", () => showTab(tab));

await loadFromHash();
