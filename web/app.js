// app.js — Super Monitor dashboard: the S4 "merged report" (定时分析报告).
// One hourly RunRecord = one hour = one data point; the charts plot the last N
// hourly reports as "one bar/point per hour". Loads RunRecord JSON from the
// tool's local server (falls back to in-memory hourly sample data for dev).
// Scope: Slow Stream + Error + latency p95/p99. No framework.

/* ------------------------------- DOM helper ------------------------------ */
function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const k in (attrs || {})) {
    if (k === "class") e.className = attrs[k];
    else if (k === "html") e.innerHTML = attrs[k];
    else if (k.startsWith("on") && typeof attrs[k] === "function") e.addEventListener(k.slice(2), attrs[k]);
    else if (attrs[k] != null) e.setAttribute(k, attrs[k]);
  }
  kids.flat().forEach((c) => { if (c != null && c !== false) e.append(c.nodeType ? c : document.createTextNode(c)); });
  return e;
}
const fmt = (n) => (n == null ? "—" : Math.round(n * 10) / 10);
function svgBox(markup) { const d = h("div"); d.innerHTML = markup; return d; }

/* ------------------------------- app state ------------------------------- */
const state = { range: "1D", type: "bar", sel: null, slowEmph: null, runs: [], source: "sample" };

/* ===================== seeded hourly sample data (dev) =================== */
function mulberry32(a) {
  return function () {
    a |= 0; a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const skewed = (rng, base, spikeMax, p) => (rng() < p ? Math.round(base + rng() * (spikeMax - base)) : Math.round(rng() * base));
function fmtId(d) {
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getUTCFullYear()}-${p(d.getUTCMonth() + 1)}-${p(d.getUTCDate())}T${p(d.getUTCHours())}${p(d.getUTCMinutes())}`;
}
const SAMPLE_MODELS = [
  { model: "glm-4.6", provider: "novita" },
  { model: "kimi-k2", provider: "DigitalOcean" },
  { model: "deepseek-v3", provider: "friendli" },
  { model: "V4 Flash", provider: "novita" },
];
function sampleRuns() {
  const rng = mulberry32(20260616);
  const base = Date.UTC(2026, 5, 16, 14, 0, 0);          // 2026-06-16 14:00 UTC
  const catNames = ["变体 D（转义终结符）", "Provider 硬截断", "Curly quote 终结符", "Content filter",
    "空响应（retry 兜住）", "良性短回复", "story 错键（reply+newSummary）"];
  const bases = [[2, 5, .15], [1, 4, .12], [0, 2, .05], [1, 3, .12], [2, 6, .12], [2, 5, .2], [0, 2, .06]];
  const trends = ["flat", "up", "flat", "flat", "down", "flat", "new"];
  const out = [];
  for (let i = 71; i >= 0; i--) {
    const end = new Date(base - i * 3600000);              // the analyzed clock hour is [start, end)
    const start = new Date(end - 3600000);
    const d = end;
    const id = fmtId(start);                               // id = the analyzed hour's START integer-hour
    const burst = rng() < 0.14;                            // a provider hiccup hour: several lanes slow
    const cats = catNames.map((nm, k) => {
      const c = skewed(rng, bases[k][0], bases[k][1], bases[k][2]);
      return { name: nm, count: c, ratePerHour: c, trend: trends[k],
        userImpact: "见 skill 分类规则", verdict: (k === 1 || k === 6) && c > 0 ? "needs_attention" : "stable_acceptable" };
    });
    const slowLanes = [];
    if (burst) {
      SAMPLE_MODELS.forEach((m, mi) => { if (rng() < 0.7 - mi * 0.12) slowLanes.push({ ...m, count: 1 + Math.floor(rng() * 2) }); });
    } else if (rng() < 0.18) {
      const m = SAMPLE_MODELS[Math.floor(rng() * SAMPLE_MODELS.length)];
      slowLanes.push({ ...m, count: 1 });
    }
    const slow = slowLanes.reduce((a, l) => a + l.count, 0);
    const slowest = slowLanes.slice().sort((a, b) => b.count - a.count)[0];
    const totalErr = cats.reduce((a, c) => a + c.count, 0);
    const attn = cats.filter((c) => c.verdict === "needs_attention" && c.count > 0).map((c) => c.name);
    out.push({
      id, schemaVersion: 1, startedAt: end.toISOString(),
      window: { startUTC: start.toISOString(), endUTC: end.toISOString(), hours: 1 },
      trigger: "scheduled", revision: "inkpal-oct20-00981-wil",
      status: attn.length ? "attention" : "ok",
      errorCategories: cats,
      attentionItems: attn.length ? [`${attn[0]} 本小时 ${cats.find((c) => c.name === attn[0]).count} 起`] : [],
      latency: {
        p50s: 4 + rng() * 3, p95s: 22 + rng() * 28 + (rng() < .1 ? 30 : 0),
        p99s: 50 + rng() * 40 + (rng() < .12 ? 60 : 0),
        slowStreamCount: slow,
        slowestLane: slowest ? { model: slowest.model, provider: slowest.provider, tps: +(0.8 + rng() * 1.5).toFixed(1), durationS: 90 + Math.round(rng() * 70) } : null,
        slowLanes: slowLanes,
        reading: slow ? "Slow Stream 集中在个别 lane" : "p95 偏高但 Slow Stream 少 = 长内容非性能问题",
      },
      fixers: null, ga4: null,
      comparisonNote: "与上一小时" + (i % 2 ? "持平" : "略降"),
    });
  }
  return out;
}

/* ------------------------------- data load ------------------------------- */
async function tryFetch(url) {
  try { const r = await fetch(url, { cache: "no-store" }); if (r.ok) { const d = await r.json(); if (Array.isArray(d)) return d; } } catch (e) {}
  return null;
}
async function loadData() {
  const runs = await tryFetch("/api/runs.json");
  if (runs && runs.length) { state.runs = runs; state.source = "live"; }
  else { state.runs = sampleRuns(); state.source = "sample"; }
}

/* --------------------------- record helpers ------------------------------ */
const dark = () => document.documentElement.getAttribute("data-theme") === "dark";
const app = () => document.getElementById("app");
const sortedRuns = () => state.runs.slice().sort((a, b) => (a.id < b.id ? -1 : 1));
// the report consumes only hourly records (1 record = 1 hour = 1 point); 8h/24h manual or legacy
// records would otherwise be plotted as a single hour and pollute the series + latest summary.
const hourlyRuns = () => sortedRuns().filter((r) => ((r.window && r.window.hours) || 24) <= 1);
const hourLabel = (id) => (id || "").slice(11, 13) + ":" + (id || "").slice(13, 15);
const dateOf = (id) => (id || "").slice(0, 10);
const trendWord = { up: "上升", down: "下降", flat: "持平", new: "新出现", gone: "消失", new_baseline: "基线" };
const trendGlyph = { up: "↑", down: "↓", flat: "→", new: "✦", gone: "○", new_baseline: "·" };

// known fixed category for a name, or null if it maps to none of the 7
const knownCat = (name) => { const c = catFor(name); return c.key === "other" ? null : c; };
// stable key for an error name: the known category key, else the raw name itself (so unmapped errors
// keep their real identity instead of collapsing into a vague "其他")
const errKey = (name) => { const c = knownCat(name); return c ? c.key : (name || "未分类"); };
// per-record {errKey: count}
function mapErrs(run) {
  const errs = {};
  (run.errorCategories || []).forEach((c) => { const k = errKey(c.name); errs[k] = (errs[k] || 0) + (c.count || 0); });
  return errs;
}
const laneKey = (l) => l.model + (l.provider ? " / " + l.provider : "");

// Buckets for charts. 1D → last 24 hourly records; 7D/30D → daily buckets (sum/max over the day).
function buckets(range) {
  const all = hourlyRuns();
  if (range === "1D") return all.slice(-24).map((r) => ({ label: hourLabel(r.id), runs: [r], rep: r }));
  const byDay = new Map();
  all.forEach((r) => { const d = dateOf(r.id); (byDay.get(d) || byDay.set(d, []).get(d)).push(r); });
  const days = [...byDay.keys()].sort();
  const take = range === "7D" ? 7 : 30;
  return days.slice(-take).map((d) => { const runs = byDay.get(d); return { label: d.slice(5), runs, rep: runs[runs.length - 1] }; });
}

// distinct slow-stream models across all runs → stable {key,name,color} series
function modelSeries() {
  const keys = [];
  hourlyRuns().forEach((r) => ((r.latency && r.latency.slowLanes) || []).forEach((l) => { const k = laneKey(l); if (!keys.includes(k)) keys.push(k); }));
  return keys.map((k, i) => ({ key: k, name: k, color: MODEL_PALETTE[i % MODEL_PALETTE.length] }));
}
// the error categories to show: the 7 fixed ones + a distinct named series for EACH unmapped category
// the skill emitted (fallback/429, CB 降权, degenerate loop, …) — every error shows its real name,
// nothing is hidden behind a vague "其他".
function errSeriesActive() {
  const extra = [], seen = {};
  hourlyRuns().forEach((r) => (r.errorCategories || []).forEach((c) => {
    if (knownCat(c.name)) return;
    const key = c.name || "未分类";
    if (!seen[key]) { seen[key] = true; extra.push({ key, name: key, color: EXTRA_PALETTE[extra.length % EXTRA_PALETTE.length] }); }
  }));
  return ERR_CATS.concat(extra);
}

function errChartData(bk, series) { return bk.map((b) => { const segs = {}; b.runs.forEach((r) => { const e = mapErrs(r); series.forEach((c) => segs[c.key] = (segs[c.key] || 0) + (e[c.key] || 0)); }); return { label: b.label, segs }; }); }
function slowChartData(bk) { return bk.map((b) => { const segs = {}; b.runs.forEach((r) => ((r.latency && r.latency.slowLanes) || []).forEach((l) => { const k = laneKey(l); segs[k] = (segs[k] || 0) + (l.count || 0); })); return { label: b.label, segs }; }); }
// missing percentiles stay null (a gap in the line) instead of collapsing to a misleading 0
function latChartData(bk) {
  return bk.map((b) => {
    let p95 = null, p99 = null;
    b.runs.forEach((r) => { const l = r.latency || {}; if (l.p95s != null) p95 = Math.max(p95 ?? 0, l.p95s); if (l.p99s != null) p99 = Math.max(p99 ?? 0, l.p99s); });
    return { label: b.label, segs: { p95: p95 == null ? null : Math.round(p95), p99: p99 == null ? null : Math.round(p99) } };
  });
}

const LAT_SERIES = [{ key: "p95", name: "p95", color: "#e8973a" }, { key: "p99", name: "p99", color: "#e0584c" }];

/* ------------------------------ check models ----------------------------- */
const SLOW_COLORS = { p95: "#e8973a", p99: "#e0584c", slow: "#8a78d6", tps: "#4f86e0" };
// the per-hour sparkline series (always last-24 hourly, range-independent)
function spark() { return hourlyRuns().slice(-24); }

function buildChecks(latest) {
  const sp = spark();
  const lat = (latest && latest.latency) || {};
  const errChecks = errSeriesActive().map((c) => {
    // aggregate ALL latest categories mapping to this key (free-form names can collapse to one known key)
    const matching = (latest.errorCategories || []).filter((x) => errKey(x.name) === c.key);
    const count = matching.reduce((a, x) => a + (x.count || 0), 0);
    const rate = matching.reduce((a, x) => a + (x.ratePerHour || 0), 0);
    const trend = matching[0] ? matching[0].trend : "flat";
    const verdict = count > 0 && matching.some((x) => x.verdict === "needs_attention") ? "needs_attention" : "stable";
    const impact = matching[0] ? matching[0].userImpact : "—";
    return {
      group: "error", key: c.key, name: c.name, color: c.color, value: String(count), unit: "起",
      rate: fmt(rate) + "/h", trend, verdict,
      hourly: sp.map((r) => mapErrs(r)[c.key] || 0),
      text: `本窗口 ${count} 起 · ${fmt(rate)}/h · 趋势${trendWord[trend] || trend}。用户影响：${impact}`,
    };
  });
  const lane = lat.slowestLane;
  const slowChecks = [
    { group: "slow", key: "p95", name: "p95 延迟", sub: "秒", color: SLOW_COLORS.p95, value: fmt(lat.p95s), unit: "s",
      rate: "p50 " + fmt(lat.p50s) + "s", trend: "flat", verdict: "stable",
      hourly: sp.map((r) => Math.round((r.latency || {}).p95s || 0)),
      text: `p95 ${fmt(lat.p95s)}s / p99 ${fmt(lat.p99s)}s。${lat.reading || "—"}` },
    { group: "slow", key: "p99", name: "p99 延迟", sub: "秒", color: SLOW_COLORS.p99, value: fmt(lat.p99s), unit: "s",
      rate: "尾部", trend: "flat", verdict: "stable",
      hourly: sp.map((r) => Math.round((r.latency || {}).p99s || 0)),
      text: `尾部延迟 p99 ${fmt(lat.p99s)}s。受最慢 lane 影响；${lat.reading || "无 timeout"}。` },
    { group: "slow", key: "slow", name: "Slow Stream", sub: "TPS<15", color: SLOW_COLORS.slow, value: String(lat.slowStreamCount ?? 0), unit: "起",
      rate: fmt((lat.slowStreamCount ?? 0)) + "/h", trend: "flat", verdict: "stable",
      hourly: sp.map((r) => (r.latency || {}).slowStreamCount || 0),
      text: `本窗口 Slow Stream ${lat.slowStreamCount ?? 0} 起。${lat.reading || "下方柱按慢速模型分色。"}` },
    { group: "slow", key: "tps", name: "最慢 lane", sub: lane ? `${lane.model} / ${lane.provider}` : "—", color: SLOW_COLORS.tps,
      value: lane && lane.tps != null ? String(lane.tps) : "—", unit: "TPS", rate: lane && lane.durationS ? lane.durationS + "s 最慢" : "—",
      trend: "flat", verdict: lane && lane.tps != null && lane.tps < 2 ? "needs_attention" : "stable",
      hourly: sp.map((r) => { const l = (r.latency || {}).slowestLane; return l && l.tps != null ? l.tps : 0; }),
      text: lane ? `最慢 lane ${lane.model} / ${lane.provider} @ ${lane.tps} TPS${lane.durationS ? "，耗时 " + lane.durationS + "s" : ""}。${lat.reading || ""}` : "本窗口无 Slow Stream。" },
  ];
  return { slowChecks, errChecks };
}

/* ------------------------------- UI atoms -------------------------------- */
function seg(options, value, onPick) {
  return h("div", { class: "seg" }, options.map((o) =>
    h("button", { class: o.v === value ? "on" : "", onclick: () => onPick(o.v) }, o.l)));
}
function checkMark(verdict) {
  const ok = verdict === "stable";
  const col = sem(ok ? "ok" : "attention", dark());
  if (ok) return h("span", { class: "ck ok", style: `border-color:${col}`,
    html: `<svg width="10" height="10" viewBox="0 0 16 16" fill="none"><path d="M3.5 8.5l3 3 6-7" stroke="${col}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>` });
  return h("span", { class: "ck bad", style: `background:${col}` }, "!");
}
function checkCard(c, selected, onClick) {
  const attn = c.verdict === "needs_attention";
  return h("div", { class: "check" + (selected ? " on" : ""), style: selected ? `border-color:${c.color};box-shadow:0 0 0 1px ${c.color}` : "", onclick: onClick },
    h("div", { class: "ch-top" }, checkMark(c.verdict), h("span", { class: "nm" }, c.name)),
    h("div", { class: "ch-val" },
      h("span", { class: "v mono" }, c.value), h("span", { class: "u" }, c.unit),
      h("span", { class: "tr", style: attn ? `color:${sem(c.trend === "up" || c.trend === "new" ? "warn" : "ok", dark())}` : "" }, trendGlyph[c.trend] || "")),
    h("div", { class: "ch-rate" }, c.rate),
    svgBox(sparklineSVG(c.hourly, c.color, 158, 26)));
}
function legendEl(items, emph, onPick) {
  return h("div", { class: "legend" }, items.map((s) => {
    const on = !emph || emph === s.key;
    return h("span", { class: (on ? "" : "dim") + (onPick ? " clickable" : ""), style: emph === s.key ? "font-weight:700" : "",
      onclick: onPick ? () => onPick(s.key) : null },
      h("span", { class: "dot", style: `background:${s.color}` }), s.name);
  }));
}

/* ------------------------------- top render ------------------------------ */
function render() {
  const y = window.scrollY;   // full-DOM rebuild resets scroll; emphasis/toggle keeps the same height, so restore it
  app().innerHTML = "";
  const runs = hourlyRuns();
  if (!runs.length) { app().append(emptyState()); return; }
  const latest = runs[runs.length - 1];
  const { slowChecks, errChecks } = buildChecks(latest);
  if (!state.sel) {
    const firstAttn = [...slowChecks, ...errChecks].find((c) => c.verdict === "needs_attention");
    state.sel = firstAttn ? { group: firstAttn.group, key: firstAttn.key } : { group: "error", key: errChecks[0].key };
  }
  const selCheck = (state.sel.group === "slow" ? slowChecks : errChecks).find((c) => c.key === state.sel.key)
    || errChecks[0];

  app().append(
    summaryStrip(latest, slowChecks, errChecks),
    cardRow(slowChecks, errChecks, selCheck),
    detailBlock(selCheck),
    graphsBlock(selCheck));
  window.scrollTo(0, y);
}

function summaryStrip(latest, slowChecks, errChecks) {
  const errTotal = (latest.errorCategories || []).reduce((a, c) => a + (c.count || 0), 0);
  const attnCount = (latest.attentionItems || []).length
    || [...slowChecks, ...errChecks].filter((c) => c.verdict === "needs_attention").length;
  const p95 = (latest.latency || {}).p95s;
  const slow = (latest.latency || {}).slowStreamCount ?? 0;
  const cells = [
    { l: "状态", v: latest.status === "ok" ? "正常" : (latest.status === "attention" ? "需关注" : "部分"), tone: latest.status === "ok" ? "ok" : "attention" },
    { l: "ERROR", v: errTotal },
    { l: "p95 延迟", v: fmt(p95) + "s" },
    { l: "Slow Stream", v: slow + " 起" },
    { l: "需关注", v: attnCount + " 项", tone: attnCount ? "attention" : "ok" },
  ];
  return h("div", { class: "report-head" },
    h("div", { class: "rh-title" },
      h("div", {}, h("div", { class: "t" }, "定时分析报告"),
        h("div", { class: "sub mono" }, latest.id.replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2") + " · " + ((latest.window && latest.window.hours) || 1) + "h 窗口 · " + (latest.trigger || "scheduled"))),
      h("div", { class: "rh-right" },
        state.source === "sample" && h("span", { class: "src-badge" }, "Sample data"),
        seg([{ l: "1 Day", v: "1D" }, { l: "7 Day", v: "7D" }, { l: "30 Day", v: "30D" }], state.range, (v) => { state.range = v; render(); renderTopbar(); }),
        h("button", { class: "icon-btn", title: "明暗切换", onclick: toggleTheme }, dark() ? "☀" : "☾"),
        copyId(latest.id))),
    h("div", { class: "summary" }, cells.map((c) =>
      h("div", { class: "sm-cell" }, h("div", { class: "l" }, c.l),
        h("div", { class: "v mono", style: c.tone ? `color:var(--${c.tone})` : "" }, String(c.v))))));
}

function copyId(id) {
  return h("button", { class: "icon-btn", title: "复制 id（粘进 Claude Code 会话追问这份报告）",
    onclick: (e) => {
      navigator.clipboard.writeText(id).then(() => { const b = e.currentTarget; const o = b.textContent; b.textContent = "✓"; setTimeout(() => b.textContent = o, 1200); });
    } }, "⧉");
}

function cardRow(slowChecks, errChecks, selCheck) {
  const attnAll = [...slowChecks, ...errChecks].filter((c) => c.verdict === "needs_attention").length;
  const row = h("div", { class: "check-row" });
  slowChecks.forEach((c) => row.append(checkCard(c, selCheck === c, () => { state.sel = { group: "slow", key: c.key }; render(); })));
  row.append(h("div", { class: "ch-divider" }));
  errChecks.forEach((c) => row.append(checkCard(c, selCheck === c, () => { state.sel = { group: "error", key: c.key }; render(); })));
  return h("div", { class: "card" },
    h("div", { class: "check-head" },
      h("span", { class: "t" }, "检查项"),
      h("span", { class: "hint" }, `延迟 ${slowChecks.length} · 错误 ${errChecks.length} · `,
        attnAll ? h("span", { style: "color:var(--attention);font-weight:600" }, `${attnAll} 项需关注`) : "全部稳定"),
      h("span", { class: "hint right" }, "延迟与错误同次产生 · 点击查看详情 →")),
    row);
}

function detailBlock(c) {
  const stable = c.verdict !== "needs_attention";
  return h("div", { class: "card detail" },
    h("div", { class: "dt-head" },
      h("span", { class: "dot", style: `background:${c.color}` }),
      h("span", { class: "nm" }, c.name),
      c.sub && h("span", { class: "sub mono" }, c.sub),
      h("span", { class: "vd " + (stable ? "ok" : "bad") }, stable ? "stable · 可接受" : "需关注"),
      h("span", { class: "cur" }, "当前 ", h("strong", { class: "mono" }, c.value + c.unit), "  ", c.rate)),
    h("p", { class: "dt-text" }, c.text));
}

function graphsBlock(selCheck) {
  const bk = buckets(state.range);
  const rangeLabel = state.range === "1D" ? "过去 24 小时 · 按小时" : state.range === "7D" ? "过去 7 天" : "过去 30 天";
  const W = ((document.querySelector("main") || {}).clientWidth || 1100) - 96;
  const graphW = Math.max(W, 360);
  const minSlot = state.range === "1D" ? 54 : state.range === "30D" ? 42 : 0;
  const models = modelSeries();
  const eseries = errSeriesActive();
  const errEmph = selCheck.group === "error" ? selCheck.key : null;
  const toggle = seg([{ l: "Bar", v: "bar" }, { l: "Line", v: "line" }], state.type, (v) => { state.type = v; render(); });
  // click a category in the legend to highlight it (error → also selects the card; slow → toggles model emphasis)
  const errPick = (k) => { state.sel = { group: "error", key: k }; render(); };
  const slowPick = (k) => { state.slowEmph = state.slowEmph === k ? null : k; render(); };

  function panel(title, markup, legendItems, emph, withToggle, onPick) {
    return h("div", { class: "panel" },
      h("div", { class: "p-head" }, h("span", { class: "p-t" }, title), withToggle && h("span", { class: "p-toggle" }, toggle)),
      svgBox(markup),
      legendItems && legendEl(legendItems, emph, onPick));
  }

  return h("div", { class: "card graphs" },
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "延迟报告"), h("span", { class: "hint" }, "p95 / p99 折线 · 慢请求按模型分色")),
    panel(`${rangeLabel} · 延迟分位 p95 / p99（秒）`,
      breakdownChart(latChartData(bk), LAT_SERIES, { type: "line", dark: dark(), graphW, minSlot, h: 190 }), LAT_SERIES, null, false),
    panel(`${rangeLabel} · Slow Stream 按慢速模型分色`,
      models.length ? breakdownChart(slowChartData(bk), models, { type: state.type, dark: dark(), emphasizeKey: state.slowEmph, graphW, minSlot, h: 220 })
        : `<div class="empty-mini">本期无 Slow Stream</div>`,
      models.length ? models : null, state.slowEmph, models.length > 0, models.length ? slowPick : null),
    h("div", { class: "panel-sep" }),
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "错误报告"), h("span", { class: "hint" }, "按错误类型分色堆叠 · 点击卡片或图例高亮该类型")),
    panel(`${rangeLabel} · 错误按类型分色堆叠`,
      breakdownChart(errChartData(bk, eseries), eseries, { type: state.type, dark: dark(), emphasizeKey: errEmph, graphW, minSlot, h: 240 }),
      eseries, errEmph, true, errPick));
}

function emptyState() {
  return h("div", { class: "card" }, h("div", { class: "empty" },
    h("div", { class: "ic", html: '<svg width="30" height="30" viewBox="0 0 26 26" fill="none"><path d="M4 14.5h4l2.2-6 3.4 11 2.6-8 1.8 3h4" stroke="var(--sub)" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>' }),
    h("h2", {}, "No runs yet"),
    h("p", {}, "工具每个整点分析最近 1 小时的生产日志。也可在菜单栏点 “Analyze now (last 1h)”，或在 server repo 手动跑 inkpal-error-analysis skill。")));
}

/* -------------------------------- topbar --------------------------------- */
function renderTopbar() {
  const tb = document.getElementById("topbar");
  tb.innerHTML = "";
  const latest = hourlyRuns().pop();
  [
    h("span", { class: "title" }, "InkPal Monitor"),
    h("span", { class: "spacer" }),
    latest && h("span", { class: "last" }, "Last run " + latest.id.replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2")),
  ].filter(Boolean).forEach((el) => tb.append(el));
}

function toggleTheme() {
  const next = dark() ? "light" : "dark";
  document.documentElement.setAttribute("data-theme", next);
  try { localStorage.setItem("sm-theme", next); } catch (e) {}
  render(); renderTopbar();
}

/* --------------------------------- boot ---------------------------------- */
(async function () {
  try { const saved = localStorage.getItem("sm-theme"); if (saved) document.documentElement.setAttribute("data-theme", saved);
    else if (matchMedia("(prefers-color-scheme: dark)").matches) document.documentElement.setAttribute("data-theme", "dark"); } catch (e) {}
  await loadData();
  renderTopbar();
  render();
})();
