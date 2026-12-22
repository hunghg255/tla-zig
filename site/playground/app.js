// The playground page: an editor, a Run button, and the result.
import { esc, highlightTla, highlightZig } from "../assets/highlight.js";
import { MARK_END, MARK_START } from "./checker.js";
import { renderStatechart } from "./statechart.js";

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
  resultPanel.innerHTML = `<p class="play-empty">Press Run to check every order of calls to this model.</p>`;
  setChart(null, `<p class="play-empty">Run the model to see the graph of its states.</p>`);
  tlaPanel.innerHTML = `<p class="play-empty">Run the model to see its TLA+ translation.</p>`;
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

$("share").addEventListener("click", async () => {
  const hash = `#code=${await pack(code.value)}&file=${encodeURIComponent(fileName)}`;
  history.replaceState(null, "", hash);
  const button = $("share");
  try {
    await navigator.clipboard.writeText(location.href);
    button.textContent = "Link copied";
  } catch {
    button.textContent = "Link is in the address bar";
  }
  setTimeout(() => (button.textContent = "Copy link"), 1800);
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
  runButton.textContent = on ? "Stop" : "Run";
  runButton.classList.toggle("stop", on);
}

runButton.addEventListener("click", () => (running ? stop() : run()));

function run() {
  stop();
  markLine(0);
  setRunning(true);
  showTab("result");
  resultPanel.innerHTML = `<p class="play-status">Translating ${esc(fileName)}…</p>`;
  setChart(null, `<p class="play-status">Checking…</p>`);
  worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module" });
  const started = performance.now();
  worker.onmessage = ({ data }) => {
    switch (data.type) {
      case "translated":
        tlaPanel.innerHTML = `<figure class="code" data-lang="TLA+"><pre><code>${highlightTla(data.tla)}</code></pre></figure><figure class="code" data-lang="TLC config"><pre><code>${esc(data.cfg)}</code></pre></figure>`;
        resultPanel.innerHTML = `<p class="play-status">Checking…</p>`;
        break;
      case "progress":
        resultPanel.innerHTML = `<p class="play-status">Checking: ${data.distinct.toLocaleString("en-US")} states so far, ${data.queue.toLocaleString("en-US")} waiting.</p>`;
        break;
      case "unsupported":
        stop();
        setChart(null, `<p class="play-empty">No graph: the file couldn't be checked.</p>`);
        showUnsupported(data);
        break;
      case "crash":
        stop();
        setChart(null, `<p class="play-empty">No graph: the check stopped.</p>`);
        resultPanel.innerHTML = verdictBlock("bad", "The playground can't check this file", `<p>${esc(data.message)}</p><p>Check it with the CLI: <code>tla-zig ${esc(fileName)}</code>.</p>`);
        break;
      case "result":
        stop();
        showResult(data.result, performance.now() - started);
        prepareChart(data.result);
        break;
    }
  };
  worker.onerror = (e) => {
    stop();
    resultPanel.innerHTML = verdictBlock("bad", "The playground stopped", `<p>${esc(e.message || "The worker failed to start.")}</p>`);
  };
  worker.postMessage({ fileName, source: code.value, maxStates: MAX_STATES });
}

// ------------------------------------------------------------------ results

const n = (x) => x.toLocaleString("en-US");
const plural = (k, word) => `${n(k)} ${word}${k === 1 ? "" : "s"}`;

function verdictBlock(tone, title, body) {
  return `<div class="verdict ${tone}"><h2>${title}</h2>${body}</div>`;
}

function showUnsupported(d) {
  if (d.line) markLine(d.line);
  const where = d.line ? ` (line ${d.line})` : "";
  if (d.stage === "parse") {
    resultPanel.innerHTML = verdictBlock("bad", "This isn't valid Zig yet", `<p>${esc(d.message)}${where}.</p>`);
  } else if (d.stage === "model") {
    resultPanel.innerHTML = verdictBlock("bad", "tla-zig can't read this model", `<p>${esc(d.message)}${where}.</p>`);
  } else {
    resultPanel.innerHTML = verdictBlock(
      "bad",
      "The TLA+ translation can't handle this file",
      `<p>${esc(d.message.replace(/; check this file with --engine native$/, ""))}${where}.</p><p>The playground runs the translation, so it checks what the translation supports. The CLI's native engine runs your real Zig and can check this file: <code>tla-zig ${esc(fileName)}</code>.</p>`,
    );
  }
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
    (st, i) => `<li><p class="step"><button type="button" class="step-n" data-state="${st.id}" title="Show in the statechart">State ${i + 1}</button> <span class="call">${esc(st.label)}</span></p>
      <dl>${r.vars.map((v, j) => `<div><dt>${esc(v)}</dt><dd>${marked(st.values[j])}</dd></div>`).join("")}</dl></li>`,
  );
  if (last) items.push(last);
  return `<ol class="play-trace">${items.join("")}</ol>`;
}

function stats(r, ms) {
  return `<p class="play-stats">${plural(r.distinct, "distinct state")}, ${plural(r.generated, "state")} generated, search depth ${n(r.depth)}, ${ms < 1000 ? `${Math.max(1, Math.round(ms))} ms` : `${(ms / 1000).toFixed(1)} s`}.</p>`;
}

function showResult(r, ms) {
  switch (r.verdict) {
    case "pass":
      resultPanel.innerHTML =
        verdictBlock("good", "No error found", `<p>Every order of calls, with every value of their parameters, keeps every rule and never panics. That holds for the values tla-zig tries for each type.</p>`) + stats(r, ms);
      break;
    case "incomplete":
      resultPanel.innerHTML =
        verdictBlock("warn", `Stopped after ${n(MAX_STATES)} states`, `<p>The search didn't finish. Make the state space smaller (fewer workers, narrower types, a guard on counters), or run the CLI: <code>tla-zig --release ${esc(fileName)}</code>.</p>`) + stats(r, ms);
      break;
    case "invariant": {
      markLine(ruleLine(r.name));
      resultPanel.innerHTML =
        verdictBlock("bad", `Rule <code>${esc(r.name)}</code> is broken`, `<p>The shortest run that breaks it takes ${plural(r.trace.length - 1, "step")}. Values that changed are marked.</p>`) +
        traceHtml(r) +
        stats(r, ms);
      break;
    }
    case "panic": {
      const { text, line } = lineOf(r.message);
      if (line) markLine(line);
      const call = r.failedCall ? `<code>${esc(r.failedCall)}</code> panics` : "The code panics";
      const last = r.failedCall
        ? `<li class="bad"><p class="step"><span class="step-n">State ${r.trace.length + 1}</span> <span class="call">${esc(r.failedCall)}</span> panics: ${esc(text)}${line ? `, line ${line}` : ""}</p></li>`
        : "";
      resultPanel.innerHTML =
        verdictBlock("bad", `${call}: ${esc(text)}`, `<p>${line ? `At line ${line}, after` : "After"} ${plural(Math.max(0, r.trace.length - 1), "step")}. Values that changed are marked.</p>`) +
        traceHtml(r, last) +
        stats(r, ms);
      break;
    }
    case "property": {
      const kinds = {
        eventually: "never happens on this run",
        always_eventually: "stops happening on this run",
        eventually_always: "never settles on this run",
        leads_to: "is not followed by the second on this run",
      };
      const last = r.loop.stutter
        ? `<li class="loop"><p class="step"><span class="step-n">Then</span> nothing happens again (stuttering), which no fairness rules out.</p></li>`
        : `<li class="loop"><p class="step"><span class="step-n">Back to state ${r.loop.to}</span> <span class="call">${esc(r.loop.label)}</span>, and round again forever.</p></li>`;
      resultPanel.innerHTML =
        verdictBlock("bad", `Temporal property <code>${esc(r.name)}</code> ${kinds[r.kind]}`, `<p>This behavior goes on forever and respects the fairness in <code>tla_config</code>, but the property fails on it.</p>`) +
        traceHtml(r, last) +
        stats(r, ms);
      break;
    }
  }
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
        ? `<p class="play-empty">The statechart shows up to ${n(r.graphLimit)} states, and this check found ${n(r.distinct)}. Make the model smaller to see its graph.</p>`
        : `<p class="play-empty">No graph for this run.</p>`,
    );
    return;
  }
  const path = r.trace.map((t) => t.id);
  const data = { graph: r.graph, vars: r.vars, path, pathLabels: r.trace.map((t) => t.label) };
  if (r.verdict === "invariant") data.badState = path[path.length - 1];
  if (r.verdict === "panic" && path.length && r.failedCall) {
    data.bad = { from: path[path.length - 1], label: r.failedCall, text: `${r.failedCall} panics: ${lineOf(r.message).text}` };
  }
  if (r.verdict === "property" && !r.loop.stutter) {
    data.loop = { from: path[path.length - 1], to: path[r.loop.to - 1], label: r.loop.label };
  }
  setChart(data, "");
}

function drawChart() {
  if (!chartData || chart) return;
  chart = renderStatechart(chartPanel, chartData);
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
  for (const t of TABS) {
    $(`tab-${t}`).setAttribute("aria-selected", String(t === name));
    $(`panel-${t}`).hidden = t !== name;
  }
  if (name === "chart") drawChart();
}
for (const t of TABS) $(`tab-${t}`).addEventListener("click", () => showTab(t));

await loadFromHash();
