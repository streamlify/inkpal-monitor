// app.js — Super Monitor dashboard logic. Loads RunRecord / WatchSession JSON
// from the tool's local server (falls back to in-memory sample data for dev),
// maps to chart shapes, renders the Trends + Deploy Watch views. No framework.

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
const fmt2 = (n) => (n == null ? "—" : (Math.round(n * 10) / 10));

/* ------------------------------- app state ------------------------------- */
const state = { view: "trend", range: 30, runs: [], watch: [], source: "sample", sel: 0 };

/* ===================== seeded sample data (dev fallback) ================== */
function mulberry32(a) {
  return function () {
    a |= 0; a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
function skewed(rng, base, spikeMax, p) { return rng() < p ? Math.round(base + rng() * (spikeMax - base)) : Math.round(rng() * base); }

function sampleRuns() {
  const rng = mulberry32(20260613);
  const out = [];
  const end = Date.UTC(2026, 5, 13);
  const names = ["变体 D（转义终结符）", "Provider 硬截断", "Curly quote 终结符", "Content filter",
    "空响应（retry 兜住）", "良性短回复", "story 错键（reply+newSummary）"];
  const bases = [[8, 22, .12], [4, 14, .10], [2, 5, .05], [6, 11, .15], [10, 24, .10], [12, 20, .20], [3, 9, .06]];
  const trends = ["flat", "flat", "flat", "flat", "flat", "down", "up"];
  for (let i = 29; i >= 0; i--) {
    const d = new Date(end - i * 86400000);
    const idx = 29 - i;
    const ds = d.toISOString().slice(0, 10);
    const partial = idx === 9;
    const cats = names.map((nm, k) => {
      const c = skewed(rng, bases[k][0], bases[k][1], bases[k][2]);
      return { name: nm, count: c, ratePerHour: +(c / 24).toFixed(2), trend: trends[k],
        userImpact: "见 skill 分类规则", verdict: k === 1 || k === 6 ? "needs_attention" : "stable_acceptable" };
    });
    const slow = skewed(rng, 5, 18, .10);
    out.push({
      id: ds + "T1203", schemaVersion: 1, startedAt: ds + "T02:03:00Z",
      window: { startUTC: ds + "T02:03:00Z", endUTC: ds + "T02:03:00Z", hours: 24 },
      trigger: idx % 7 === 5 ? "catchup" : "scheduled",
      revision: "inkpal-oct20-00" + (400 + idx) + "-x" + idx,
      status: partial ? "partial" : "ok",
      errorCategories: cats,
      attentionItems: [],
      latency: { p50s: 5 + rng() * 3, p95s: 20 + rng() * 50 + (rng() < .1 ? 30 : 0),
        p99s: 50 + rng() * 50 + (rng() < .12 ? 70 : 0), slowStreamCount: slow,
        slowestLane: slow ? { model: "glm-4.6", provider: "novita", tps: +(0.8 + rng()).toFixed(1), durationS: 120 + Math.round(rng() * 50) } : null,
        reading: "p95 偏高但 Slow Stream 少 → 长内容生成，非性能问题" },
      fixers: { unescapedFired: skewed(rng, 14, 30, .1), curlyFired: skewed(rng, 5, 12, .08), passthrough: skewed(rng, 40, 70, .05) },
      ga4: partial ? null : {
        exceptions: { exception_story_parse: { incomplete: skewed(rng, 14, 28, .12), empty: skewed(rng, 2, 6, .1) },
          exception_summarization: { "": skewed(rng, 4, 9, .05) }, exception_rc_fetch: { "": skewed(rng, 6, 14, .08) } },
        firstCharBuckets: { "2s": 340 + Math.round(rng() * 40), "2_5s": 380 + Math.round(rng() * 40), "5_10s": 160 + Math.round(rng() * 50), "10_20s": 60 + Math.round(rng() * 30) },
        tokenByTier: { Mini: 0, Tool: 120, Pro: 500, Pro_Deep: 80, Pro_Max: 0, Ultra: 0 }, creditConsume: 120, creditUsed: 80 },
      comparisonNote: "总量较上期" + (idx % 2 ? "↓" : "持平") + "，fixer 触发计数持平。",
    });
  }
  return out;
}

function sampleWatch() {
  return [{
    id: "2026-06-13T1148-inkpal-00427", schemaVersion: 1,
    revision: "inkpal-oct20-00427-x7q", deployedAt: "2026-06-13T01:48:00Z", startedAt: "2026-06-13T01:49:00Z",
    status: "attention",
    deployContext: { gitHash: "1dcf1fd", commitTitle: "StreamParser 转义终结符兜底",
      summary: "本次只动了 StreamParser 转义处理，未碰 story schema。" },
    watchFocus: [
      { text: "diff 改了转义处理 → 盯 变体 D / Curly quote 是否回升", status: "flagged" },
      { text: "新增 deepseek-v3 lane → 盯该 lane 硬截断率与 TPS", status: "ok" },
      { text: "story schema 未变 → story 错键应保持基线", status: "ok" },
    ],
    schedule: ["+5m", "+10m", "+30m", "+1h", "+4h"],
    checkpoints: [
      { offset: "+5m", at: "2026-06-13T01:54:00Z", categories: [], focusHit: false, newSignature: false, verdict: "ok", note: "无新错误，3 项关注均未触发。" },
      { offset: "+10m", at: "2026-06-13T01:59:00Z", categories: [{ name: "变体 D（转义终结符）", count: 1 }], focusHit: false, newSignature: false, verdict: "ok", note: "1 起变体 D（V4 Flash），量级正常，retry 兜住。" },
      { offset: "+30m", at: "2026-06-13T02:19:00Z", categories: [{ name: "变体 D（转义终结符）", count: 2 }], focusHit: true, newSignature: false, verdict: "needs_attention", note: "命中关注项 #1：变体 D 累计 3 起 / 0.3·h，与本次改动相关，但仍低且 retry 兜住——留意，暂不回滚。" },
      { offset: "+1h", at: "2026-06-13T02:49:00Z", categories: [{ name: "变体 D（转义终结符）", count: 0 }], focusHit: false, newSignature: false, verdict: "ok", note: "无新增，变体 D 趋于平稳。" },
    ],
    finalVerdict: null,
  }, {
    id: "2026-06-11T1630-inkpal-00426", schemaVersion: 1,
    revision: "inkpal-oct20-00426-k2p", deployedAt: "2026-06-11T06:30:00Z", startedAt: "2026-06-11T06:31:00Z",
    status: "ended",
    deployContext: { gitHash: "909e493", commitTitle: "接入 deepseek-v3 lane", summary: "新增 deepseek-v3 provider lane。" },
    watchFocus: [{ text: "新 lane → 盯硬截断率与 TPS", status: "ok" }],
    schedule: ["+5m", "+10m", "+30m", "+1h", "+4h"],
    checkpoints: [
      { offset: "+5m", at: "2026-06-11T06:35:00Z", categories: [], focusHit: false, newSignature: false, verdict: "ok", note: "无新错误。" },
      { offset: "+1h", at: "2026-06-11T07:30:00Z", categories: [{ name: "Provider 硬截断", count: 1 }], focusHit: false, newSignature: false, verdict: "ok", note: "1 起硬截断，TPS 正常。" },
      { offset: "+4h", at: "2026-06-11T10:30:00Z", categories: [], focusHit: false, newSignature: false, verdict: "ok", note: "4h 平稳。" },
    ],
    finalVerdict: { overallStatus: "ok", text: "观察 4h · 5 检查点。新 lane 硬截断、TPS 均在基线内。结论：部署稳定。" },
  }];
}

/* ------------------------------- data load ------------------------------- */
async function tryFetch(url) {
  try { const r = await fetch(url, { cache: "no-store" }); if (r.ok) { const d = await r.json(); if (Array.isArray(d)) return d; } } catch (e) {}
  return null;
}
async function loadData() {
  const runs = await tryFetch("/api/runs.json");
  const watch = await tryFetch("/api/watch-sessions.json");
  if (runs) { state.runs = runs; state.watch = watch || []; state.source = "live"; }
  else { state.runs = sampleRuns(); state.watch = sampleWatch(); state.source = "sample"; }
}

/* ----------------------------- run → chart day --------------------------- */
function mapRun(run) {
  const errs = {};
  (run.errorCategories || []).forEach((c) => { const k = catFor(c.name).key; errs[k] = (errs[k] || 0) + (c.count || 0); });
  const totalErr = Object.values(errs).reduce((a, b) => a + b, 0);
  const lat = run.latency || {};
  let ga4fam = null;
  if (run.ga4 && run.ga4.exceptions) { ga4fam = {}; for (const [ev, labels] of Object.entries(run.ga4.exceptions)) ga4fam[ev] = Object.values(labels).reduce((a, b) => a + b, 0); }
  const fx = run.fixers || {};
  return {
    dateStr: (run.id || "").slice(0, 10), status: run.status === "partial" ? "partial" : "ok", totalErr, errs,
    latency: { p50: lat.p50s || 0, p95: lat.p95s || 0, p99: lat.p99s || 0, slow: lat.slowStreamCount || 0 },
    ga4fam, fixers: { unescaped: fx.unescapedFired || 0, curly: fx.curlyFired || 0, passthrough: fx.passthrough || 0 },
    raw: run,
  };
}
// Calendar-day series for trend charts. Daily (non-manual) runs only — a 1h
// manual run's counts are not comparable with 24h reports and would fake a dip.
// Calendar days with no daily run become status:"missing" (hatched, never zero).
function buildCalendarDays(runs, rangeDays) {
  const daily = new Map();
  runs.filter((r) => r.trigger !== "manual").forEach((r) => {
    const ds = (r.id || "").slice(0, 10);
    const prev = daily.get(ds);
    if (!prev || prev.id < r.id) daily.set(ds, r);
  });
  // anchor on the last day that has data (avoids flagging "today missing" before the daily run fires)
  const anchor = [...daily.keys()].sort().pop()
    || runs.map((r) => (r.id || "").slice(0, 10)).sort().pop();
  if (!anchor) return [];
  const end = new Date(anchor + "T00:00:00Z").getTime();
  const out = [];
  for (let i = rangeDays - 1; i >= 0; i--) {
    const ds = new Date(end - i * 86400000).toISOString().slice(0, 10);
    const run = daily.get(ds);
    out.push(run ? mapRun(run)
      : { dateStr: ds, status: "missing", totalErr: 0, errs: {}, latency: null, ga4fam: null, fixers: null });
  }
  return out;
}

// top GA4 families across runs → line series
function ga4Series(days) {
  const tot = {};
  days.forEach((d) => { if (d.ga4fam) for (const [k, v] of Object.entries(d.ga4fam)) tot[k] = (tot[k] || 0) + v; });
  const palette = ["#cf83c0", "#4f86e0", "#3fa9bd", "#c2a04f", "#8a78d6"];
  return Object.entries(tot).sort((a, b) => b[1] - a[1]).slice(0, 4)
    .map(([k], i) => ({ key: k, label: k.replace(/^exception_/, ""), color: palette[i % palette.length] }));
}

/* ------------------------------- rendering ------------------------------- */
const dark = () => document.documentElement.getAttribute("data-theme") === "dark";
const app = () => document.getElementById("app");

function seg(options, value, onPick) {
  return h("div", { class: "seg" }, options.map((o) =>
    h("button", { class: o.v === value ? "on" : "", onclick: () => onPick(o.v) }, o.l)));
}

function card(title, hint, pri, right, ...body) {
  return h("div", { class: "card" },
    h("div", { class: "card-head" },
      pri && h("span", { class: "pri mono" }, pri),
      h("span", { class: "t" }, title),
      hint && h("span", { class: "hint" }, hint),
      right && h("span", { class: "right" }, right)),
    ...body);
}
function legend(items) { // items: [{color,label,line}]
  return h("div", { class: "legend" }, items.map((it) =>
    h("span", {}, h("span", { class: it.line ? "line" : "dot", style: `background:${it.color}` }), it.label)));
}
function svgBox(markup) { const d = h("div"); d.innerHTML = markup; return d; }

// dismissed "need attention" banners — keyed by run id, so a NEW attention run reappears (mirrors the menu-bar ack)
const ATTN_KEY = "sm-dismissedAttn";
function isAttnDismissed(id) {
  try { return JSON.parse(localStorage.getItem(ATTN_KEY) || "[]").includes(id); } catch (e) { return false; }
}
function dismissAttn(id) {
  try {
    const arr = JSON.parse(localStorage.getItem(ATTN_KEY) || "[]");
    if (!arr.includes(id)) { arr.push(id); localStorage.setItem(ATTN_KEY, JSON.stringify(arr.slice(-50))); }
  } catch (e) {}
}

function attentionPanel(latest) {
  const items = (latest && latest.attentionItems) || [];
  if (!items.length) {
    const total = latest ? (latest.errorCategories || []).reduce((a, c) => a + (c.count || 0), 0) : 0;
    return h("div", { class: "attn ok" },
      h("span", { class: "badge", html: '<svg width="15" height="15" viewBox="0 0 16 16" fill="none"><path d="M3.5 8.5l3 3 6-7" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>' }),
      h("div", {}, h("div", { class: "title" }, "All clear"),
        h("div", { class: "sub" }, `Latest run · no attention items · ${total} ERROR classified`)));
  }
  if (latest && isAttnDismissed(latest.id)) return null;   // dismissed for this report — hide until a new attention run
  return h("div", { class: "attn bad" },
    h("div", { class: "head" }, h("span", { class: "badge" }, "!"), h("span", { class: "title" }, `${items.length} need attention`),
      h("button", { class: "attn-x", title: "Dismiss — won't show again for this report",
        onclick: () => { dismissAttn(latest.id); render(); } }, "×")),
    h("div", {}, items.map((it) => {
      const txt = typeof it === "string" ? it : it.text;
      return h("div", { class: "item" }, h("span", { class: "pip", style: `background:var(--attention)` }), h("span", { class: "txt" }, txt));
    })));
}

function tile(label, value, unit, sub, tone) {
  return h("div", { class: "tile" },
    h("div", { class: "l" }, label),
    h("div", { class: "v mono", style: tone ? `color:var(--${tone})` : "" }, String(value), unit && h("span", { class: "u" }, unit)),
    sub && h("div", { class: "s" }, sub));
}

function statusBadge(s) {
  const map = { ok: ["ok", "ok"], partial: ["warn", "partial"], attention: ["attention", "attention"], watching: ["accent", "watching"], ended: ["ok", "ended"] };
  const [tone, label] = map[s] || map.ok;
  return h("span", { class: "badge-status", style: `color:var(--${tone})` }, h("span", { class: "d", style: `background:var(--${tone})` }), label);
}
const triggerLabel = { scheduled: "scheduled", manual: "manual", catchup: "catchup" };

/* -------- copy-id (§6.1) -------- */
function copyButtons(id) {
  const prompt = `InkPal Monitor report ${id} — I want to ask: `;
  const mk = (label, text, primary) => h("button", { class: "btn" + (primary ? " primary" : ""), onclick: (e) => {
    navigator.clipboard.writeText(text).then(() => { const b = e.target; const o = b.textContent; b.textContent = "Copied ✓"; b.classList.add("copied"); setTimeout(() => { b.textContent = o; b.classList.remove("copied"); }, 1400); });
  } }, label);
  return h("div", { class: "copy-row" },
    mk("Copy follow-up prompt", prompt, true),
    mk("Copy id only", id, false),
    h("span", { class: "hint", style: "align-self:center;color:var(--faint);font-size:11.5px" }, "paste into a Claude Code session to ask about this report"));
}

/* ============================ Trends view ============================== */
function renderTrend() {
  const runsAll = state.runs.slice().sort((a, b) => (a.id < b.id ? -1 : 1));
  const days = buildCalendarDays(runsAll, state.range);
  const latest = runsAll[runsAll.length - 1];
  if (!runsAll.length) return emptyState();

  const W = Math.min((document.querySelector("main") || {}).clientWidth || 1100, 1132) - 32;
  const half = (W - 14) / 2;
  const ld = mapRun(latest);
  const clientExTotal = ld.ga4fam ? Object.values(ld.ga4fam).reduce((a, b) => a + b, 0) : null;
  const series = ga4Series(days);

  const fcb = latest.ga4 && latest.ga4.firstCharBuckets ? latest.ga4.firstCharBuckets : null;
  let buckets = [];
  if (fcb) {
    const tot = Object.values(fcb).reduce((a, b) => a + b, 0) || 1;
    buckets = Object.entries(fcb).map(([k, v]) => ({ label: k.replace(/_/g, "–"), pct: Math.round((v / tot) * 100) }));
  }

  return h("div", { class: "stack" },
    attentionPanel(latest),
    h("div", { class: "tiles" },
      tile(`ERROR (${(latest.window && latest.window.hours) || 24}h)`, (latest.errorCategories || []).reduce((a, c) => a + (c.count || 0), 0), null, "latest", null),
      tile("p95 latency", fmt2(ld.latency.p95), "s", `p99 ${fmt2(ld.latency.p99)}s`, null),
      tile("Slow Stream", ld.latency.slow, " evts", ld.latency.slow > 10 ? "spike" : "normal", ld.latency.slow > 10 ? "attention" : null),
      tile("Client exceptions", clientExTotal == null ? "—" : clientExTotal, clientExTotal == null ? null : " evts", clientExTotal == null ? "GA4 skipped" : "story_parse etc.", null)),
    card("Error trend", "by day · count; hatched = missing day", "01", null,
      svgBox(stackedErrorChart(days, dark(), W, 210)),
      legend(CATS.map((c) => ({ color: c.color, label: c.name })))),
    h("div", { class: "grid2" },
      card("Latency + Slow Stream", "p50 / p95 / p99 · seconds", "02", null,
        svgBox(latencyChart(days, dark(), half, 196)),
        legend([{ color: dark() ? "#5fb0ff" : "#2f7fe0", label: "p50", line: 1 }, { color: dark() ? "#e8973a" : "#c47619", label: "p95", line: 1 }, { color: dark() ? "#ff7d6e" : "#e0584c", label: "p99", line: 1 }])),
      card("Client events (GA4)", "exception_* families", "03", null,
        series.length ? svgBox(ga4LineChart(days, series, dark(), half, 196)) : h("div", { class: "hint", style: "padding:20px 0;color:var(--faint)" }, "No GA4 data"),
        series.length && legend(series.map((s) => ({ color: s.color, label: s.label, line: 1 }))))),
    h("div", { class: "grid2" },
      card("time_to_firstChar buckets", "latest run", "04", null,
        buckets.length ? svgBox(hbarBuckets(buckets, dark(), half, "#4f86e0")) : h("div", { class: "hint", style: "padding:20px 0;color:var(--faint)" }, "No GA4 for this window")),
      card("fixer health", "trigger count trend", "05", null,
        svgBox(fixerChart(days, dark(), half, 120)),
        legend([{ color: "#4f86e0", label: "Unescaped", line: 1 }, { color: "#3fa9bd", label: "Curly", line: 1 }, { color: dark() ? "#5a5e68" : "#c4c7cf", label: "PASSTHROUGH", line: 1 }]))),
    card("Run history", "click a row for the full report", "06", null, runHistory(runsAll)));
}

function runHistory(runsAll) {
  const rows = runsAll.slice().reverse();
  const tb = h("tbody");
  rows.forEach((r) => {
    const attn = (r.attentionItems || []).length;
    const errs = (r.errorCategories || []).reduce((a, c) => a + (c.count || 0), 0);
    tb.append(h("tr", { class: "clickable", onclick: () => openRunDetail(r) },
      h("td", { class: "mono", style: "color:var(--sub)" }, r.id.replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2")),
      h("td", {}, (r.window && r.window.hours || 24) + "h"),
      h("td", {}, h("span", { class: "badge-trigger" }, triggerLabel[r.trigger] || r.trigger)),
      h("td", {}, statusBadge(r.status)),
      h("td", { class: "mono", style: "text-align:right" }, r.status === "partial" ? "partial" : errs),
      h("td", { style: "text-align:right;font-weight:600;color:" + (attn ? "var(--attention)" : "var(--faint)") }, attn || "0")));
  });
  return h("table", {},
    h("thead", {}, h("tr", {}, ["Time", "Window", "Trigger", "Status", "ERROR", "Attention"].map((t, i) =>
      h("th", { style: i >= 4 ? "text-align:right" : "" }, t)))), tb);
}

function emptyState() {
  return h("div", { class: "card" }, h("div", { class: "empty" },
    h("div", { class: "ic", html: '<svg width="30" height="30" viewBox="0 0 26 26" fill="none"><path d="M4 14.5h4l2.2-6 3.4 11 2.6-8 1.8 3h4" stroke="var(--sub)" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>' }),
    h("h2", {}, "No runs yet"),
    h("p", {}, "The menu bar tool runs a daily analysis of the last 24h of production logs. You can also click 'Analyze now' in the menu bar, or run the inkpal-error-analysis skill manually in the server repo.")));
}

/* --------------------------- run detail (modal) -------------------------- */
const trendGlyph = { up: "↑", down: "↓", flat: "→", new: "✦", gone: "○", new_baseline: "·" };
function openRunDetail(r) {
  const lat = r.latency || {};
  const rows = (r.errorCategories || []).map((c) => {
    const col = c.verdict === "needs_attention" ? "var(--attention)" : c.verdict === "resolved" ? "var(--ok)" : "var(--sub)";
    return h("tr", {},
      h("td", {}, h("span", { class: "cat-dot" }, h("span", { class: "d", style: `background:${catFor(c.name).color}` }), c.name)),
      h("td", { class: "mono", style: "text-align:right" }, c.count),
      h("td", { class: "mono", style: "text-align:right;color:var(--sub)" }, c.ratePerHour),
      h("td", { style: "color:var(--sub)" }, (trendGlyph[c.trend] || "") + " " + c.trend),
      h("td", { style: "color:var(--sub)" }, c.userImpact || ""),
      h("td", { style: `text-align:right;font-weight:600;font-size:11px;color:${col}` }, c.verdict === "needs_attention" ? "attention" : c.verdict === "resolved" ? "resolved" : "stable"));
  });
  const slow = lat.slowestLane;
  const body = h("div", { class: "mbody" },
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "①"), "Classification"),
    h("table", {}, h("thead", {}, h("tr", {}, ["Category", "count", "/h", "trend", "user impact", "verdict"].map((t, i) =>
      h("th", { style: i === 1 || i === 2 || i === 5 ? "text-align:right" : "" }, t)))), h("tbody", {}, rows)),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "②"), "Attention"),
    (r.attentionItems || []).length
      ? h("ul", { style: "margin:0;padding-left:18px;font-size:12.5px;line-height:1.7" }, r.attentionItems.map((t) => h("li", {}, typeof t === "string" ? t : t.text)))
      : h("div", { class: "hint", style: "color:var(--faint)" }, "none"),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "③"), "Latency"),
    h("p", { style: "font-size:12.5px;margin:0;line-height:1.65" },
      `p50 ${fmt2(lat.p50s)}s / p95 ${fmt2(lat.p95s)}s / p99 ${fmt2(lat.p99s)}s · Slow Stream ${lat.slowStreamCount ?? 0}.`,
      slow ? ` slowest lane ` : "", slow ? h("code", {}, `${slow.model} / ${slow.provider} @ ${slow.tps} TPS, ${slow.durationS}s`) : "",
      lat.reading ? h("div", { style: "color:var(--sub);margin-top:4px" }, lat.reading) : ""),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "④"), "vs. previous"),
    h("p", { style: "font-size:12.5px;color:var(--sub);margin:0;line-height:1.65" }, r.comparisonNote || "—"),
    copyButtons(r.id));
  showModal(`${r.id.slice(0, 10)} · ${(r.window && r.window.hours) || 24}h 报告`,
    [h("span", { class: "badge-trigger" }, triggerLabel[r.trigger] || r.trigger), statusBadge(r.status),
     h("span", { class: "mono", style: "margin-left:auto;font-size:11.5px;color:var(--faint)" }, "revision · " + r.revision)],
    body);
}

function showModal(title, metaRow, body) {
  const overlay = h("div", { class: "overlay", onclick: (e) => { if (e.target === overlay) overlay.remove(); } },
    h("div", { class: "modal" },
      h("div", { class: "mhead", style: "position:relative" },
        h("button", { class: "close", onclick: () => overlay.remove() }, "✕"),
        h("h2", {}, title),
        h("div", { style: "display:flex;align-items:center;gap:10px;margin-top:6px" }, metaRow)),
      body));
  document.body.append(overlay);
}

/* ============================ Deploy Watch view ============================== */
function renderDeploy() {
  if (!state.watch.length) return h("div", { class: "card" }, h("div", { class: "empty" },
    h("h2", {}, "No deploy-watch sessions"),
    h("p", {}, "Click 'Start deploy watch' in the menu bar and pick a revision; the tool runs deploy-watch at +5m/+10m/+30m/+1h/+4h checkpoints and shows results here.")));
  const sessions = state.watch.slice().sort((a, b) => (a.id < b.id ? 1 : -1));
  if (state.sel >= sessions.length) state.sel = 0;
  const cur = sessions[state.sel];
  const list = h("div", { class: "sess-list" }, sessions.map((s, i) =>
    h("div", { class: "sess" + (i === state.sel ? " on" : ""), onclick: () => { state.sel = i; render(); } },
      h("div", { class: "r mono" }, s.revision.replace("inkpal-oct20-", "")),
      h("div", { class: "m" }, s.id.slice(0, 15).replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2") + " · ", statusBadge(s.status)))));
  return h("div", { class: "deploy-wrap" }, list, deployDetail(cur));
}

function deployDetail(s) {
  const dc = s.deployContext || {};
  const focus = h("div", {}, (s.watchFocus || []).map((f) =>
    h("div", { class: "focus" }, h("span", { class: "fp", style: `background:var(--${f.status === "flagged" ? "attention" : "ok"})` }),
      h("span", {}, f.text))));
  const tl = h("div", { class: "timeline" }, (s.checkpoints || []).map((cp) => {
    const hit = cp.focusHit || cp.newSignature || cp.verdict === "needs_attention";
    const cats = (cp.categories || []).filter((c) => c.count).map((c) => `${c.name} ×${c.count}`).join(", ") || "no new errors";
    return h("div", { class: "cp" + (hit ? " hit" : "") },
      h("div", { class: "off mono" }, cp.offset),
      h("div", { class: "body" },
        h("div", { style: "font-size:12.5px;font-weight:600;color:" + (hit ? "var(--attention)" : "var(--text)") }, cats, hit ? "  ⚠️" : ""),
        h("div", { style: "font-size:12px;color:var(--sub);margin-top:3px;line-height:1.5" }, cp.note || "")));
  }));
  const children = [
    card(s.revision, dc.commitTitle || "", null,
      h("span", { class: "right" }, statusBadge(s.status)),
      h("div", { style: "font-size:12.5px;color:var(--sub);line-height:1.6" }, dc.summary || ""),
      dc.gitHash && h("div", { class: "mono", style: "font-size:11px;color:var(--faint);margin-top:6px" }, "commit " + dc.gitHash + " · deployed " + (s.deployedAt || "").slice(0, 16).replace("T", " "))),
    card("Watch focus (watchFocus)", "set by Claude from the diff", null, null, focus),
    card("Checkpoint timeline", (s.schedule || []).join(" / "), null, null, tl),
  ];
  if (s.finalVerdict) children.push(h("div", { class: "verdict-card " + (s.finalVerdict.overallStatus === "ok" ? "ok" : "bad") },
    h("div", { style: "font-weight:650;color:var(--" + (s.finalVerdict.overallStatus === "ok" ? "ok" : "attention") + ")" }, s.finalVerdict.overallStatus === "ok" ? "✓ Deploy stable" : "⚠️ Needs attention"),
    h("div", { style: "font-size:12.5px;color:var(--sub);margin-top:4px;line-height:1.55" }, s.finalVerdict.text)));
  else children.push(h("div", { class: "verdict-card", style: "background:var(--inset);color:var(--sub);font-size:12.5px" }, "Watching… final verdict at the last checkpoint."));
  children.push(copyButtons(s.id));
  return h("div", { class: "stack" }, ...children);
}

/* ------------------------------- top render ------------------------------ */
function render() {
  app().innerHTML = "";
  app().append(state.view === "trend" ? renderTrend() : renderDeploy());
}

function renderTopbar() {
  const tb = document.getElementById("topbar");
  tb.innerHTML = "";
  const latest = state.runs.slice().sort((a, b) => (a.id < b.id ? -1 : 1)).pop();
  [
    h("span", { class: "title" }, "InkPal Monitor"),
    seg([{ l: "Trends", v: "trend" }, { l: "Deploy Watch", v: "deploy" }], state.view, (v) => { state.view = v; render(); renderTopbar(); }),
    state.source === "sample" && h("span", { class: "src-badge" }, "Sample data"),
    h("span", { class: "spacer" }),
    state.view === "trend" && seg([{ l: "7d", v: 7 }, { l: "30d", v: 30 }, { l: "90d", v: 90 }], state.range, (v) => { state.range = v; render(); renderTopbar(); }),
    latest && h("span", { class: "last" }, "Last run " + latest.id.replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2")),
    h("button", { class: "icon-btn", title: "明暗切换", onclick: toggleTheme }, dark() ? "☀" : "☾"),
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
