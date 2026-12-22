// The statechart: every state the checker visited, as cards in layers by
// breadth-first depth, with an arrow for each action between them. The path
// to the bug is drawn in amber, the state where it broke in red.
import { esc } from "../assets/highlight.js";

const FONT = 12;
const LINE = 17;
const PAD_X = 12;
const PAD_Y = 10;
const GAP_X = 36;
const GAP_Y = 84;
const MAX_CHARS = 44;
const MAX_LABELED_EDGES = 120;

function textWidth(text) {
  const c = textWidth.canvas ?? (textWidth.canvas = document.createElement("canvas"));
  const ctx = c.getContext("2d");
  ctx.font = `${FONT}px "Atkinson Hyperlegible Mono", ui-monospace, monospace`;
  return ctx.measureText(text).width;
}

const clip = (s) => (s.length > MAX_CHARS ? `${s.slice(0, MAX_CHARS - 1)}…` : s);

/**
 * Draws the chart into `root`.
 * - graph: { nodes: [{ id, depth, initial, values }], edges: [{ from, to, label }] }
 * - vars: state variable names
 * - path: state ids of the counterexample, in order (may be empty)
 * - pathLabels: the call that led to each of them
 * - bad: { from, label, text } when a call panicked (drawn as an extra card)
 * - loop: { from, to, label } for a temporal counterexample's loop
 * - words: the texts of one language, from words.js
 * Returns { focus(stateId) }.
 */
export function renderStatechart(root, { graph, vars, path = [], pathLabels = [], bad = null, loop = null, badState = null, words }) {
  // ---------------------------------------------------------------- cards
  const nodes = graph.nodes.map((n) => ({
    ...n,
    title: words.state(n.id + 1),
    lines: n.values.map((v, i) => `${vars[i]} = ${v}`),
  }));
  if (bad) {
    const from = nodes[bad.from];
    nodes.push({ id: "bad", depth: from.depth + 1, title: words.chart.panic, lines: wrap(bad.text, MAX_CHARS), isPanic: true });
  }
  const byId = new Map(nodes.map((n) => [n.id, n]));

  let width = 0;
  for (const n of nodes) {
    for (const l of [n.initial ? `${n.title} (${words.chart.start})` : n.title, ...n.lines]) width = Math.max(width, textWidth(clip(l)));
  }
  const cardW = Math.ceil(width) + PAD_X * 2;
  const cardH = (n) => PAD_Y * 2 + LINE * (n.lines.length + 1);
  const rowH = Math.max(...nodes.map(cardH));

  // ---------------------------------------------------------------- edges
  const merged = new Map();
  const addEdge = (from, to, label, kind) => {
    const key = `${from}>${to}`;
    const e = merged.get(key);
    if (e) {
      if (!e.labels.includes(label)) e.labels.push(label);
      if (kind) e.kind = kind;
    } else merged.set(key, { from, to, labels: [label], kind });
  };
  for (const e of graph.edges) addEdge(e.from, e.to, e.label, null);
  // The graph lacks the last step when the search stopped at a broken rule,
  // so the path adds its own edges.
  for (let i = 1; i < path.length; i++) addEdge(path[i - 1], path[i], pathLabels[i], "path");
  if (loop) addEdge(loop.from, loop.to, loop.label, "loop");
  if (bad) addEdge(bad.from, "bad", bad.label, "bad");
  const edges = [...merged.values()].filter((e) => byId.has(e.from) && byId.has(e.to));

  // ---------------------------------------------------------------- layout
  // Layers by depth, then a few sweeps that order each layer by the average
  // position of its neighbors in the layer above (or below).
  const layers = [];
  for (const n of nodes) (layers[n.depth] ??= []).push(n);
  for (let i = 0; i < layers.length; i++) layers[i] ??= [];
  const pos = new Map();
  const index = () => layers.forEach((l) => l.forEach((n, i) => pos.set(n.id, i)));
  index();
  const parents = new Map(nodes.map((n) => [n.id, []]));
  const children = new Map(nodes.map((n) => [n.id, []]));
  for (const e of edges) {
    const a = byId.get(e.from);
    const b = byId.get(e.to);
    if (b.depth === a.depth + 1) {
      parents.get(b.id).push(a.id);
      children.get(a.id).push(b.id);
    }
  }
  const sweep = (from, to, step, links) => {
    for (let d = from; d !== to; d += step) {
      const layer = layers[d];
      const score = new Map(
        layer.map((n) => {
          const ns = links.get(n.id);
          return [n.id, ns.length ? ns.reduce((s, x) => s + pos.get(x), 0) / ns.length : pos.get(n.id)];
        }),
      );
      layer.sort((a, b) => score.get(a.id) - score.get(b.id) || pos.get(a.id) - pos.get(b.id));
      layer.forEach((n, i) => pos.set(n.id, i));
    }
  };
  for (let k = 0; k < 4; k++) {
    sweep(1, layers.length, 1, parents);
    sweep(layers.length - 2, -1, -1, children);
  }
  index();

  const widest = Math.max(...layers.map((l) => l.length));
  const totalW = widest * cardW + (widest - 1) * GAP_X;
  for (const [d, layer] of layers.entries()) {
    const w = layer.length * cardW + (layer.length - 1) * GAP_X;
    const left = (totalW - w) / 2;
    layer.forEach((n, i) => {
      n.x = left + i * (cardW + GAP_X);
      n.y = d * (rowH + GAP_Y);
      n.h = cardH(n);
    });
  }
  const totalH = layers.length * rowH + (layers.length - 1) * GAP_Y;

  // ---------------------------------------------------------------- drawing
  const labelAll = edges.length <= MAX_LABELED_EDGES;
  // Labels that would overlap one already placed are shown on hover only;
  // labels on the bug's path are placed first.
  const placed = [];
  const fits = (x, y, text) => {
    const w = textWidth(text) * (11 / FONT) + 8;
    const box = [x - w / 2, y - 8, x + w / 2, y + 8];
    if (placed.some((b) => box[0] < b[2] && b[0] < box[2] && box[1] < b[3] && b[1] < box[3])) return false;
    placed.push(box);
    return true;
  };
  const order = edges.map((e, i) => i).sort((a, b) => Number(!edges[a].kind) - Number(!edges[b].kind));
  const svgOf = [];
  for (const i of order) svgOf[i] = drawEdge(edges[i], i);
  const edgeSvg = svgOf.join("");
  function drawEdge(e, i) {
    {
      const a = byId.get(e.from);
      const b = byId.get(e.to);
      let d;
      let mid;
      const back = b.depth <= a.depth;
      if (!back) {
        const x1 = a.x + cardW / 2;
        const y1 = a.y + a.h;
        const x2 = b.x + cardW / 2;
        const y2 = b.y;
        const c = Math.max(30, (y2 - y1) / 2);
        d = `M${x1},${y1} C${x1},${y1 + c} ${x2},${y2 - c} ${x2},${y2 - 6}`;
        mid = bezier([x1, y1], [x1, y1 + c], [x2, y2 - c], [x2, y2], 0.5);
      } else {
        // Back to an earlier (or the same) layer: around the right side.
        const x1 = a.x + cardW;
        const y1 = a.y + a.h / 2;
        const x2 = b.x + cardW;
        const y2 = b.y + b.h / 2;
        const out = 50 + Math.abs(a.depth - b.depth) * 12 + (i % 4) * 8;
        d = `M${x1},${y1} C${x1 + out},${y1} ${x2 + out},${y2} ${x2 + 6},${y2}`;
        mid = bezier([x1, y1], [x1 + out, y1], [x2 + out, y2], [x2, y2], 0.5);
      }
      const label = e.labels.length > 3 ? `${e.labels.slice(0, 2).join(", ")} +${e.labels.length - 2}` : e.labels.join(", ");
      // Arrows back up the chart are drawn quietly, their labels on hover.
      const showLabel = (e.kind || (labelAll && !back)) && fits(mid[0], mid[1], label);
      return `<g class="edge${back ? " back" : ""}${e.kind ? ` ${e.kind}` : ""}" data-from="${e.from}" data-to="${e.to}">
        <path d="${d}" marker-end="url(#arrow${e.kind ? `-${e.kind}` : ""})"><title>${esc(e.labels.join(", "))}</title></path>
        <text class="edge-label${showLabel ? "" : " quiet"}" x="${mid[0]}" y="${mid[1]}">${esc(label)}</text>
      </g>`;
    }
  }

  const pathSet = new Set(path);
  const nodeSvg = nodes
    .map((n) => {
      const cls = ["card"];
      if (n.initial) cls.push("start");
      if (pathSet.has(n.id)) cls.push("path");
      if (n.isPanic || n.id === badState) cls.push("bad");
      if (n.cut) cls.push("cut");
      const lines = n.lines
        .map((l, i) => `<text x="${PAD_X}" y="${PAD_Y + LINE * (i + 2) - 4}">${esc(clip(l))}</text>`)
        .join("");
      return `<g class="${cls.join(" ")}" data-id="${n.id}" transform="translate(${n.x},${n.y})" tabindex="0">
        <title>${esc([n.title, ...n.lines].join("\n"))}</title>
        <rect width="${cardW}" height="${n.h}" rx="7"/>
        <text class="card-title" x="${PAD_X}" y="${PAD_Y + LINE - 4}">${esc(n.title)}${n.initial ? ` (${words.chart.start})` : ""}</text>
        ${lines}
      </g>`;
    })
    .join("");

  // The minimap: every card at a glance, and the part in view as a frame.
  const extra = 120; // room for arrows around the right side
  const mapW = totalW + extra;
  const mapScale = Math.min(180 / mapW, 130 / totalH);
  const mapSvg = nodes
    .map((n) => {
      const tone = n.isPanic || n.id === badState ? "bad" : pathSet.has(n.id) ? "path" : "";
      return `<rect class="mini ${tone}" x="${n.x}" y="${n.y}" width="${cardW}" height="${n.h}"/>`;
    })
    .join("");

  root.innerHTML = `<div class="chart">
    <div class="chart-tools">
      <button type="button" data-zoom="in" aria-label="${words.chart.zoomIn}">+</button>
      <button type="button" data-zoom="out" aria-label="${words.chart.zoomOut}">−</button>
      <button type="button" data-zoom="fit">${words.chart.fit}</button>
      <p class="chart-legend"><span><i class="key start"></i>${words.chart.start}</span> <span><i class="key path"></i>${words.chart.path}</span> <span><i class="key bad"></i>${words.chart.bad}</span></p>
    </div>
    <svg class="chart-svg" role="img" aria-label="${words.chart.label(nodes.length)}">
      <defs>
        ${["", "-path", "-loop", "-bad"].map((k) => `<marker id="arrow${k}" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" class="arrow${k}"/></marker>`).join("")}
      </defs>
      <g class="viewport">${edgeSvg}${nodeSvg}</g>
    </svg>
    <svg class="chart-map" aria-hidden="true" width="${Math.max(60, mapW * mapScale)}" height="${Math.max(30, totalH * mapScale)}" viewBox="0 0 ${mapW} ${totalH}">
      ${mapSvg}
      <rect class="mini-view" vector-effect="non-scaling-stroke"/>
    </svg>
  </div>`;

  // ---------------------------------------------------------------- pan and zoom
  const svg = root.querySelector(".chart-svg");
  const vp = root.querySelector(".viewport");
  let scale = 1;
  let tx = 0;
  let ty = 0;
  const margin = 40;
  const map = root.querySelector(".chart-map");
  const frame = root.querySelector(".mini-view");
  const apply = () => {
    vp.setAttribute("transform", `translate(${tx},${ty}) scale(${scale})`);
    const r = svg.getBoundingClientRect();
    frame.setAttribute("x", -tx / scale);
    frame.setAttribute("y", -ty / scale);
    frame.setAttribute("width", r.width / scale);
    frame.setAttribute("height", r.height / scale);
  };
  new ResizeObserver(() => svg.isConnected && apply()).observe(svg);
  const fit = () => {
    const r = svg.getBoundingClientRect();
    // Fit the whole chart when that keeps the text readable; otherwise fit
    // the width (or stay readable) and let the reader pan down.
    const whole = Math.min(1.1, (r.width - margin * 2) / (totalW + extra), (r.height - margin * 2) / totalH);
    scale = Math.max(whole, 0.05);
    tx = (r.width - (totalW + extra) * scale) / 2;
    ty = margin;
    apply();
  };
  // The first view: the whole chart if its text stays readable, otherwise
  // readable text from the start state, panned to show it.
  const start = () => {
    fit();
    if (scale >= 0.75) return;
    const r = svg.getBoundingClientRect();
    const first = nodes.find((x) => x.initial) ?? nodes[0];
    scale = 0.85;
    tx = Math.min(margin, r.width / 2 - (first.x + cardW / 2) * scale);
    tx = Math.max(tx, r.width - margin - (totalW + extra) * scale);
    ty = margin;
    apply();
  };
  const zoomAt = (factor, cx, cy) => {
    const next = Math.min(3, Math.max(0.05, scale * factor));
    tx = cx - ((cx - tx) * next) / scale;
    ty = cy - ((cy - ty) * next) / scale;
    scale = next;
    apply();
  };
  svg.addEventListener(
    "wheel",
    (e) => {
      e.preventDefault();
      const r = svg.getBoundingClientRect();
      if (e.ctrlKey || e.metaKey || Math.abs(e.deltaY) > Math.abs(e.deltaX) * 2) {
        zoomAt(Math.exp(-e.deltaY * (e.ctrlKey ? 0.01 : 0.0015)), e.clientX - r.left, e.clientY - r.top);
      } else {
        tx -= e.deltaX;
        apply();
      }
    },
    { passive: false },
  );
  // One pointer pans. Two fingers zoom around the point between them, and
  // pan as that point moves.
  const pointers = new Map();
  const grip = () => {
    const [a, b = a] = [...pointers.values()];
    return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, spread: Math.hypot(a.x - b.x, a.y - b.y) };
  };
  svg.addEventListener("pointerdown", (e) => {
    if (pointers.size === 2) return;
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    svg.setPointerCapture(e.pointerId);
    svg.classList.add("dragging");
  });
  svg.addEventListener("pointermove", (e) => {
    if (!pointers.has(e.pointerId)) return;
    const before = grip();
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    const now = grip();
    tx += now.x - before.x;
    ty += now.y - before.y;
    if (before.spread > 0 && now.spread > 0) {
      const r = svg.getBoundingClientRect();
      zoomAt(now.spread / before.spread, now.x - r.left, now.y - r.top);
    } else apply();
  });
  const end = (e) => {
    pointers.delete(e.pointerId);
    if (pointers.size === 0) svg.classList.remove("dragging");
  };
  svg.addEventListener("pointerup", end);
  svg.addEventListener("pointercancel", end);
  // Click or drag on the minimap to look at that part of the chart.
  const lookAt = (e) => {
    const p = new DOMPoint(e.clientX, e.clientY).matrixTransform(map.getScreenCTM().inverse());
    const r = svg.getBoundingClientRect();
    tx = r.width / 2 - p.x * scale;
    ty = r.height / 2 - p.y * scale;
    apply();
  };
  map.addEventListener("pointerdown", (e) => {
    map.setPointerCapture(e.pointerId);
    lookAt(e);
  });
  map.addEventListener("pointermove", (e) => {
    if (e.buttons & 1) lookAt(e);
  });
  root.querySelector(".chart-tools").addEventListener("click", (e) => {
    const z = e.target.closest("button")?.dataset.zoom;
    const r = svg.getBoundingClientRect();
    if (z === "in") zoomAt(1.25, r.width / 2, r.height / 2);
    else if (z === "out") zoomAt(0.8, r.width / 2, r.height / 2);
    else if (z === "fit") fit();
  });

  // ---------------------------------------------------------------- hover
  const highlight = (id) => {
    svg.classList.toggle("focusing", id !== null);
    for (const g of svg.querySelectorAll(".card")) g.classList.toggle("near", g.dataset.id === String(id));
    for (const g of svg.querySelectorAll(".edge")) {
      const near = id !== null && (g.dataset.from === String(id) || g.dataset.to === String(id));
      g.classList.toggle("near", near);
      if (near) {
        g.classList.add("near");
        for (const c of svg.querySelectorAll(`.card[data-id="${g.dataset.from}"], .card[data-id="${g.dataset.to}"]`)) c.classList.add("near");
      }
    }
  };
  for (const g of svg.querySelectorAll(".card")) {
    g.addEventListener("pointerenter", () => highlight(g.dataset.id));
    g.addEventListener("pointerleave", () => highlight(null));
    g.addEventListener("focus", () => highlight(g.dataset.id));
    g.addEventListener("blur", () => highlight(null));
  }

  start();
  return {
    fit,
    focus(id) {
      const n = byId.get(id);
      if (!n) return;
      const r = svg.getBoundingClientRect();
      scale = Math.max(scale, 0.9);
      tx = r.width / 2 - (n.x + cardW / 2) * scale;
      ty = r.height / 3 - n.y * scale;
      apply();
      highlight(String(id));
    },
  };
}

function bezier(p0, p1, p2, p3, t) {
  const u = 1 - t;
  return [0, 1].map((k) => u * u * u * p0[k] + 3 * u * u * t * p1[k] + 3 * u * t * t * p2[k] + t * t * t * p3[k]);
}

function wrap(text, width) {
  const words = text.split(" ");
  const lines = [""];
  for (const w of words) {
    const cur = lines[lines.length - 1];
    if (cur && cur.length + w.length + 1 > width) lines.push(w);
    else lines[lines.length - 1] = cur ? `${cur} ${w}` : w;
  }
  return lines;
}
