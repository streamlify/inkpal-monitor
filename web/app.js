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
const state = { range: "1D", type: "bar", selRun: null, errEmph: null, warnEmph: null, slowEmph: null, reportCollapsed: false, runs: [], source: "sample", scroll: {}, details: {}, gen: 0, detailBase: null };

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
const CFG = self.INKPAL_CONFIG || {};
const dbBase = () => ((CFG.firebase && CFG.firebase.databaseURL) || "").replace(/\/$/, "");
const configured = (v) => v && !String(v).includes("REPLACE_ME");

async function tryFetch(url) {
  try { const r = await fetch(url, { cache: "no-store" }); if (r.ok) { const d = await r.json(); if (Array.isArray(d)) return d; } } catch (e) {}
  return null;
}
// parsed JSON of any shape (RTDB returns an object keyed by id), or null
async function tryFetchJSON(url) {
  try { const r = await fetch(url, { cache: "no-store" }); if (r.ok) return await r.json(); } catch (e) {}
  return null;
}
// An index holds one projected record per run — the fields the cards, charts and legends need. It is
// a strict subset of the full record, so everything below renders the same over either; the detail
// panel fills in the rest per-id via loadDetail(), from whichever source served the index.
// Deliberately unscoped: truncating history would reshuffle the all-time colour order
// modelSeries()/extraColorMap() depend on.
//
// The tool's own server only ever listens on loopback, and its index costs no cross-region round
// trip, so it is tried first when the page is served from it — the cloud copy is for every other
// device. /api/runs.json stays as the last resort: full records, hence no detail fetch at all.
const onLoopback = () => location.hostname === "127.0.0.1" || location.hostname === "localhost";

async function loadData() {
  let runs = null, source = null, detailBase = null;
  const base = dbBase();
  if (onLoopback()) {
    const d = await tryFetchJSON("/api/index.json");
    if (Array.isArray(d) && d.length) { runs = d; source = "local"; detailBase = "/api/runs/"; }
  }
  if (!runs && configured(base)) {
    const d = await tryFetchJSON(base + "/index.json");  // RTDB: {id: record} | array | null
    if (d && typeof d === "object") {
      runs = Array.isArray(d) ? d : Object.values(d); source = "live"; detailBase = base + "/runs/";
    }
  }
  if (!runs) { runs = await tryFetch("/api/runs.json"); if (runs) source = "local"; }   // full records
  // fresh index records replace the merged-in detail, so the cache goes with them — a record can be
  // re-published under the same id, and a stale detail would then mask the new counts
  if (runs && runs.length) {
    state.runs = runs; state.source = source; state.detailBase = detailBase;
    state.details = {}; state.gen++; return;
  }
  // A failed or empty refresh must not wipe data already on screen — refreshOnReturn calls this on
  // every foreground, so overwriting here would swap real runs for samples on any network blip.
  if (state.source === "live" || state.source === "local") return;
  state.runs = sampleRuns(); state.source = "sample"; state.detailBase = null;
}

// The fields only runReport() reads, fetched when a run is first selected and kept for the session.
// No detailBase means the records already carry them; on failure the panel degrades to the index.
async function loadDetail(id) {
  if (!id || !state.detailBase || state.details[id]) return false;
  const gen = state.gen;
  state.details[id] = "pending";    // claim it now so a second click can't fire the same request
  const d = await tryFetchJSON(state.detailBase + encodeURIComponent(id) + ".json");
  // a refresh landed while this was in flight: its records (and its cache) replaced ours, so this
  // response describes data that is no longer on screen
  if (state.gen !== gen) return false;
  if (!d || typeof d !== "object") { delete state.details[id]; return false; }
  state.details[id] = true;
  const i = state.runs.findIndex((r) => r.id === id);
  // full record wins: its errorCategories/latency carry the detail fields the index trimmed off.
  // attnCount goes with them — runStats prefers the real attentionItems once they are here.
  if (i >= 0) state.runs[i] = Object.assign({}, state.runs[i], d);
  return true;
}
// true once a run actually carries its detail fields — "pending" is a claim, not an arrival, so a
// panel drawn while the fetch is in flight still reads as not-yet-loaded rather than as empty
const hasDetail = (run) => !state.detailBase || state.details[run.id] === true;
// render() picks the selected run, so the detail fetch can only follow it
const renderWithDetail = () => { render(); loadDetail(state.selRun).then((got) => got && render()); };

/* ------------------------ access gate + push ---------------------------- */
// Client-side password gate — UI-only (the RTDB read URL is world-readable). Unset password
// (or "REPLACE_ME") disables the gate for local/dev.
function passwordGate() {
  const pw = CFG.dashboardPassword;
  if (!configured(pw)) return true;
  // cache is bound to the current password → changing the password re-locks every device
  try { if (localStorage.getItem("sm-authed") === pw) return true; } catch (e) {}
  if (window.prompt("请输入访问口令") === pw) {
    try { localStorage.setItem("sm-authed", pw); } catch (e) {}
    return true;
  }
  return false;
}

const pushConfigured = () => "serviceWorker" in navigator && typeof firebase !== "undefined"
  && "Notification" in window && configured(CFG.vapidPublicKey) && configured(dbBase());

// Register the FCM service worker, get this device's token, and write it to RTDB /pushTokens so the
// Mac app can push threshold alerts here. Assumes notification permission is already granted.
async function registerPushToken() {
  const reg = await navigator.serviceWorker.register("/firebase-messaging-sw.js");
  if (!firebase.apps.length) firebase.initializeApp(CFG.firebase);
  const token = await firebase.messaging().getToken({ vapidKey: CFG.vapidPublicKey, serviceWorkerRegistration: reg });
  if (token) await fetch(dbBase() + "/pushTokens/" + encodeURIComponent(token) + ".json",
    { method: "PUT", headers: { "Content-Type": "application/json" }, body: "true" });
}

// iOS delivers Web Push only to a home-screen-installed PWA, and its permission prompt must be
// triggered by a user gesture — so when permission isn't decided yet, surface a button and request
// inside its click handler; when already granted, register silently on load.
async function initPush() {
  if (!pushConfigured()) return;
  if (Notification.permission === "granted") { try { await registerPushToken(); } catch (e) { console.warn("push register failed", e); } return; }
  if (Notification.permission === "denied") return;
  showEnablePushButton();
}

function showEnablePushButton() {
  if (document.getElementById("enable-push")) return;
  const btn = h("button", { id: "enable-push", class: "enable-push", onclick: async () => {
    try {
      if ((await Notification.requestPermission()) === "granted") await registerPushToken();
    } catch (e) { console.warn("push enable failed", e); }
    btn.remove();
  } }, "🔔 启用手机推送");
  document.body.append(btn);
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
// display times come from the window's UTC timestamps converted to LOCAL (ids are written in UTC,
// so labelling off the id would show UTC). window.startUTC = the analyzed clock hour's start.
const _p2 = (n) => String(n).padStart(2, "0");
const startUTCof = (r) => (r.window && r.window.startUTC) || r.startedAt || null;
const localHM = (utc) => { const d = new Date(utc); return _p2(d.getHours()) + ":" + _p2(d.getMinutes()); };
const localDateKey = (utc) => { const d = new Date(utc); return d.getFullYear() + "-" + _p2(d.getMonth() + 1) + "-" + _p2(d.getDate()); };
const localStamp = (utc) => localDateKey(utc) + " " + localHM(utc);
const labelHM = (r) => { const u = startUTCof(r); return u ? localHM(u) : hourLabel(r.id); };
const dayKey = (r) => { const u = startUTCof(r); return u ? localDateKey(u) : dateOf(r.id); };
const stampOf = (r) => { const u = startUTCof(r); return u ? localStamp(u) : (r.id || "").replace("T", " ").replace(/(\d{2})(\d{2})$/, "$1:$2"); };
const trendWord = { up: "上升", down: "下降", flat: "持平", new: "新出现", gone: "消失", new_baseline: "基线" };
const trendGlyph = { up: "↑", down: "↓", flat: "→", new: "✦", gone: "○", new_baseline: "·" };

// known fixed category for an errorCategory entry, or null if it maps to none of the canonical set
const knownCat = (entry) => { const c = catForEntry(entry); return c.key === "other" ? null : c; };
// stable key for an entry: its canonical key, else the raw name itself (so unmapped errors
// keep their real identity instead of collapsing into a vague "其他")
const errKey = (entry) => { const c = knownCat(entry); return c ? c.key : ((entry && entry.name) || "未分类"); };
// per-record {errKey: count}
function mapErrs(run) {
  const errs = {};
  (run.errorCategories || []).forEach((c) => { const k = errKey(c); errs[k] = (errs[k] || 0) + (c.count || 0); });
  return errs;
}
const laneKey = (l) => l.model + (l.provider ? " / " + l.provider : "");

// Buckets for charts. 1D → last 24 hourly records; 7D/30D → daily buckets (sum/max over the day).
function buckets(range) {
  const all = hourlyRuns();
  if (range === "1D") return all.slice(-24).map((r) => ({ label: labelHM(r), runs: [r], rep: r }));
  const byDay = new Map();
  all.forEach((r) => { const d = dayKey(r); (byDay.get(d) || byDay.set(d, []).get(d)).push(r); });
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
// stable color for each unmapped category name, assigned in all-time appearance order — so a chart bar
// and the report dot for the same name always agree, regardless of which range the chart is scoped to.
function extraColorMap() {
  const used = new Set(ERR_CATS.map((c) => c.color));        // never reuse a canonical category's color
  const pool = EXTRA_PALETTE.filter((c) => !used.has(c));
  const pal = pool.length ? pool : EXTRA_PALETTE;
  const m = {}; let n = 0;
  hourlyRuns().forEach((r) => (r.errorCategories || []).forEach((c) => {
    if (knownCat(c)) return;
    const key = c.name || "未分类";
    if (!(key in m)) m[key] = pal[n++ % pal.length];
  }));
  return m;
}
// the error categories to show, scoped to the runs actually plotted (default = all hourly): only the
// canonical families that occur in those runs (zero-count families dropped so the legend stays short)
// + a distinct named series for EACH unmapped name — every error shows its real name, nothing hidden
// behind a vague "其他".
// sev: "error" | "warning" — unmapped (extra) names resolve to "error" via sevOf's own fallback
// (the catch-all "other" bucket carries no sev), so they only ever surface in the error-scoped call.
function errSeriesActive(runs, sev) {
  runs = runs || hourlyRuns();
  sev = sev || "error";
  const total = {}, extra = [], seen = {}, ec = extraColorMap();
  runs.forEach((r) => (r.errorCategories || []).forEach((c) => {
    if (sevOf(c) !== sev) return;
    const k = errKey(c); total[k] = (total[k] || 0) + (c.count || 0);
    if (knownCat(c)) return;
    const key = c.name || "未分类";
    if (!seen[key]) { seen[key] = true; extra.push({ key, name: key, color: ec[key] }); }
  }));
  return ERR_CATS.filter((c) => (c.sev || "error") === sev && (total[c.key] || 0) > 0).concat(extra);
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

/* --------------------------- run report helpers -------------------------- */
const triggerLabel = { scheduled: "定时", manual: "手动", catchup: "补跑" };
const CLOCK_SVG = `<svg width="13" height="13" viewBox="0 0 16 16" fill="none"><circle cx="8" cy="8" r="6.2" stroke="currentColor" stroke-width="1.4"/><path d="M8 4.4V8l2.4 1.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
// run-card top-right badge: clock icon for 定时, nothing for 手动, small label for 补跑
function trgBadge(trigger) {
  if (trigger === "manual") return null;
  if (trigger === "scheduled") return h("span", { class: "trg clock", title: "定时", html: CLOCK_SVG });
  return h("span", { class: "trg" }, triggerLabel[trigger] || trigger || "");
}
// per-key colors, consistent with the error chart series (so report dots match the bars). Range-
// independent: every canonical color + every all-time extra color, so any selected run's dots resolve.
function errColorMap() { const m = {}; ERR_CATS.forEach((c) => (m[c.key] = c.color)); return Object.assign(m, extraColorMap()); }
const errColorOf = (entry, map) => map[errKey(entry)] || "#9aa0aa";
function modelColorMap() { const m = {}; modelSeries().forEach((s) => (m[s.key] = s.color)); return m; }

const SLOW_ALERT_PER_H = 10;   // Slow Stream rate (per hour) that flags a run regardless of skill status
function runStats(run) {
  const lat = run.latency || {};
  const hours = (run.window && run.window.hours) || 1;
  const slow = lat.slowStreamCount ?? 0;
  const slowHigh = slow / Math.max(hours, 1) >= SLOW_ALERT_PER_H;
  const status = run.status || "ok";
  const cats = run.errorCategories || [];
  return {
    errTotal: cats.reduce((a, c) => a + (sevOf(c) === "error" ? (c.count || 0) : 0), 0),
    warnTotal: cats.reduce((a, c) => a + (sevOf(c) === "warning" ? (c.count || 0) : 0), 0),
    p95: lat.p95s, p99: lat.p99s, slow, slowHigh,
    // the real array wins whenever it is loaded; attnCount is the index-only stand-in
    attn: run.attentionItems ? run.attentionItems.length : (run.attnCount || 0), status,
    // effective health for the icon: errors (skill status) OR a slow-stream spike → attention
    eff: slowHigh && status === "ok" ? "attention" : status,
  };
}
function statusDot(status) {
  const ok = status === "ok";
  const col = sem(ok ? "ok" : status === "partial" ? "warn" : "attention", dark());
  if (ok) return h("span", { class: "ck ok", style: `border-color:${col}`,
    html: `<svg width="10" height="10" viewBox="0 0 16 16" fill="none"><path d="M3.5 8.5l3 3 6-7" stroke="${col}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>` });
  return h("span", { class: "ck bad", style: `background:${col}` }, status === "partial" ? "·" : "!");
}

/* ------------------------------- UI atoms -------------------------------- */
function seg(options, value, onPick) {
  return h("div", { class: "seg" }, options.map((o) =>
    h("button", { class: o.v === value ? "on" : "", onclick: () => onPick(o.v) }, o.l)));
}
// one card per analysis run — the button that loads that run's full report below
function runCard(run, selected) {
  const s = runStats(run);
  const col = sem(s.eff === "ok" ? "ok" : s.eff === "partial" ? "warn" : "attention", dark());
  return h("div", { class: "runcard" + (selected ? " on" : ""),
    style: selected ? `border-color:${col};box-shadow:0 0 0 1px ${col}` : "",
    onclick: () => { state.selRun = run.id; renderWithDetail(); } },
    h("div", { class: "rc-top" }, statusDot(s.eff), h("span", { class: "tm mono" }, stampOf(run)), trgBadge(run.trigger)),
    h("div", { class: "rc-row" },
      h("span", { class: "v mono", style: s.errTotal ? "" : "color:var(--sub)" }, String(s.errTotal)),
      h("span", { class: "u" }, "错误"),
      h("span", { class: "v mono", style: "color:var(--sub)" }, String(s.warnTotal)),
      h("span", { class: "u" }, "警告"),
      s.attn ? h("span", { class: "rc-attn" }, `${s.attn} 关注`) : null),
    h("div", { class: "rc-row" },
      h("span", { class: "v mono slow" + (s.slowHigh ? " hot" : "") }, String(s.slow)),
      h("span", { class: "u" }, "slow"),
      h("span", { class: "rc-meta mono" }, `p95 ${fmt(s.p95)}s · ${(run.window && run.window.hours) || 1}h`)));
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
  const y = window.scrollY;   // full-DOM rebuild resets scroll; restore vertical + horizontal offsets
  app().innerHTML = "";
  // ALL runs (hourly + catchup + manual), ordered by the SAME time shown on the card (window start,
  // local) so position always matches the displayed time — id-order diverges for manual/multi-hour runs
  const runs = state.runs.slice().sort((a, b) =>
    ((startUTCof(a) ? Date.parse(startUTCof(a)) : 0) - (startUTCof(b) ? Date.parse(startUTCof(b)) : 0)) || (a.id < b.id ? -1 : 1));
  if (!runs.length) { app().append(emptyState()); return; }
  if (!state.selRun || !runs.some((r) => r.id === state.selRun)) state.selRun = runs[runs.length - 1].id;
  const sel = runs.find((r) => r.id === state.selRun);

  app().append(reportHead(sel), runCardsRow(runs), runReport(sel), graphsBlock());
  // restore (or default-to-rightmost = latest) horizontal scroll for the run row + chart plots.
  // listener added AFTER the programmatic set so restoring doesn't self-record.
  app().querySelectorAll("[data-scrollkey]").forEach((el) => {
    const k = el.getAttribute("data-scrollkey");
    el.scrollLeft = k in state.scroll ? state.scroll[k] : el.scrollWidth;
    el.addEventListener("scroll", () => { state.scroll[k] = el.scrollLeft; });
  });
  window.scrollTo(0, y);
}

function reportHead(sel) {
  return h("div", { class: "report-head slim" },
    h("div", { class: "rh-title" },
      h("div", {}, h("div", { class: "t" }, "InkPal Monitor 报告"),
        h("div", { class: "sub mono" }, "趋势图：过去 " + (state.range === "1D" ? "24 小时（按小时）" : state.range === "7D" ? "7 天" : "30 天"))),
      h("div", { class: "rh-right" },
        state.source === "sample" && h("span", { class: "src-badge" }, "Sample data"),
        seg([{ l: "1 Day", v: "1D" }, { l: "7 Day", v: "7D" }, { l: "30 Day", v: "30D" }], state.range, (v) => { state.range = v; state.scroll = {}; render(); renderTopbar(); }),
        h("button", { class: "icon-btn", title: "明暗切换", onclick: toggleTheme }, dark() ? "☀" : "☾"))));
}

// transient "copied" chip — fades in, auto-hides
function toast(msg) {
  const el = h("div", { class: "toast" }, msg);
  document.body.append(el);
  requestAnimationFrame(() => el.classList.add("show"));
  setTimeout(() => { el.classList.remove("show"); setTimeout(() => el.remove(), 250); }, 1400);
}
function copyId(id) {
  return h("button", { class: "id-copy mono", title: "点击复制 report id（粘进 Claude Code 会话追问这份报告）",
    onclick: () => { navigator.clipboard.writeText(id).then(() => toast("已复制 report id ✓"), () => toast("复制失败")); } }, "id " + id + "  ⧉");
}

function runCardsRow(runs) {
  const recent = runs.slice(-48);                 // cap the row; oldest→newest (latest on the right)
  const row = h("div", { class: "runcard-row", "data-scrollkey": "runs" });
  recent.forEach((r) => row.append(runCard(r, r.id === state.selRun)));
  return h("div", { class: "card" },
    h("div", { class: "check-head" },
      h("span", { class: "t" }, "分析报告"),
      h("span", { class: "hint" }, `${recent.length} 次 · 每整点自动 + 手动`),
      h("span", { class: "hint right" }, "点击任意一次查看完整报告 ↓")),
    row);
}

// the selected run's full report, rendered from its RunRecord
function runReport(run) {
  const s = runStats(run), lat = run.latency || {};
  const cmap = errColorMap(), mmap = modelColorMap();
  const tone = s.eff === "ok" ? "ok" : s.eff === "partial" ? "warn" : "attention";
  const allCats = (run.errorCategories || []).slice().sort((a, b) => (b.count || 0) - (a.count || 0));
  const errCats = allCats.filter((c) => sevOf(c) === "error");
  const warnCats = allCats.filter((c) => sevOf(c) === "warning");
  const metric = (l, v, t) => h("div", { class: "sm-cell" }, h("div", { class: "l" }, l),
    h("div", { class: "v mono", style: t ? `color:var(--${t})` : "" }, String(v)));
  const catRow = (c) => {
    const attn = c.verdict === "needs_attention";
    return h("tr", {},
      h("td", {}, h("span", { class: "cat-dot" }, h("span", { class: "d", style: `background:${errColorOf(c, cmap)}` }), c.name)),
      h("td", { class: "num mono" }, String(c.count ?? 0)),
      h("td", { class: "num mono sub" }, fmt(c.ratePerHour) + "/h"),
      h("td", { class: "sub" }, (trendGlyph[c.trend] || "") + " " + (trendWord[c.trend] || c.trend || "")),
      h("td", { class: "sub" }, c.userImpact || "—"),
      h("td", { class: "num", style: `color:var(--${attn ? "attention" : "ok"});font-weight:600` }, attn ? "需关注" : "stable"));
  };
  const catTable = (cats, emptyLabel) => h("table", { class: "rp-table" },
    h("thead", {}, h("tr", {}, ["类别", "数量", "频率", "趋势", "用户影响", "判定"].map((t, i) =>
      h("th", { class: i === 1 || i === 2 || i === 5 ? "num" : "" }, t)))),
    h("tbody", {}, cats.length ? cats.map(catRow) : [h("tr", {}, h("td", { colspan: "6", class: "sub" }, emptyLabel))]));
  const slowLanes = (lat.slowLanes || []).filter((l) => l.count);
  // "无" is a finding; a detail fetch that hasn't landed is not one — never report the second as the first
  const pending = !hasDetail(run);
  const unknown = pending ? "详情未加载" : "无";
  const laneStr = lat.slowestLane ? `${lat.slowestLane.model} / ${lat.slowestLane.provider} @ ${lat.slowestLane.tps} TPS${lat.slowestLane.durationS ? "，" + lat.slowestLane.durationS + "s" : ""}` : unknown;
  const collapsed = state.reportCollapsed;

  const head = h("div", { class: "rp-head" },
    h("div", { class: "rp-title" },
      h("button", { class: "rp-toggle", title: collapsed ? "展开" : "折叠",
        onclick: () => { state.reportCollapsed = !state.reportCollapsed; render(); } }, collapsed ? "▸" : "▾"),
      statusDot(s.eff),
      h("span", { class: "dt" }, stampOf(run)),
      h("span", { class: "badge-window" }, ((run.window && run.window.hours) || 1) + "h"),
      h("span", { class: "badge-trigger" }, triggerLabel[run.trigger] || run.trigger || ""),
      collapsed ? h("span", { class: "rp-mini mono" }, `ERROR ${s.errTotal} · WARN ${s.warnTotal} · p95 ${fmt(s.p95)}s · slow ${s.slow}${s.attn ? " · " + s.attn + " 关注" : ""}`) : null),
    h("div", { class: "rp-right" }, run.revision && h("span", { class: "rev mono" }, run.revision), copyId(run.id)));

  if (collapsed) return h("div", { class: "card report collapsed" }, head);

  return h("div", { class: "card report" }, head,
    h("div", { class: "summary" },
      metric("状态", s.eff === "ok" ? "正常" : s.eff === "partial" ? "部分" : "需关注", tone),
      // ERROR alone reads as scary or harmless depending on volume — pair it with the
      // request denominator whenever traffic was captured.
      metric("ERROR", run.traffic ? `${s.errTotal} / ${run.traffic.requests}` : String(s.errTotal)),
      metric("WARNING", String(s.warnTotal)),
      // recomputed from the error-only total: records written before `severity` existed store an
      // errorRatePct that still includes warnings, and the RTDB copies never get re-backfilled.
      run.traffic ? metric("错误率", (run.traffic.requests ? Math.round(s.errTotal / run.traffic.requests * 100000) / 1000 : run.traffic.errorRatePct) + "%") : null,
      metric("p95", fmt(s.p95) + "s"),
      metric("p99", fmt(s.p99) + "s"),
      metric("Slow Stream", s.slow + " 起", s.slowHigh ? "attention" : null),
      metric("需关注", s.attn + " 项", s.attn ? "attention" : "ok")),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "①"), "错误分类"),
    catTable(errCats, "本次无错误"),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "②"), "警告（已兜住 / 无用户影响）"),
    catTable(warnCats, "本次无警告"),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "③"), "延迟与 Slow Stream"),
    h("p", { class: "rp-text" }, `p50 ${fmt(lat.p50s)}s / p95 ${fmt(lat.p95s)}s / p99 ${fmt(lat.p99s)}s · Slow Stream ${s.slow} 起`
      + (lat.slowNonStreamCount ? ` · 非流式慢调用 ${lat.slowNonStreamCount} 起（中位 ${fmt(lat.slowNonStreamMedianS)}s）` : "")
      + "。最慢 lane：", h("code", {}, laneStr),
      lat.reading ? h("span", { class: "sub", style: "display:block;margin-top:5px" }, lat.reading) : ""),
    slowLanes.length ? h("div", { class: "lanes" }, slowLanes.map((l) =>
      h("span", { class: "lane" }, h("span", { class: "d", style: `background:${mmap[laneKey(l)] || "#9aa0ac"}` }), `${l.model}${l.provider ? " / " + l.provider : ""} ×${l.count}`))) : null,
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "④"), "需关注"),
    (run.attentionItems || []).length
      ? h("ul", { class: "rp-list" }, run.attentionItems.map((t) => h("li", {}, typeof t === "string" ? t : t.text)))
      : h("p", { class: "sub", style: "margin:0" }, pending && s.attn ? `${s.attn} 项，详情未加载` : "无"),
    h("div", { class: "subh" }, h("span", { class: "n mono" }, "⑤"), "与上期对比"),
    h("p", { class: "rp-text sub", style: "margin:0" }, run.comparisonNote || (pending ? unknown : "—")));
}

function graphsBlock() {
  const bk = buckets(state.range);
  const rangeLabel = state.range === "1D" ? "过去 24 小时 · 按小时" : state.range === "7D" ? "过去 7 天" : "过去 30 天";
  const W = ((document.querySelector("main") || {}).clientWidth || 1100) - 96;
  const graphW = Math.max(W, 360);
  const minSlot = state.range === "1D" ? 54 : state.range === "30D" ? 42 : 0;
  const models = modelSeries();
  const runsInView = bk.flatMap((b) => b.runs);                 // scope error/warning series to the runs actually plotted
  const eseries = errSeriesActive(runsInView, "error");
  const wseries = errSeriesActive(runsInView, "warning");
  const errEmph = state.errEmph, warnEmph = state.warnEmph;
  const toggle = seg([{ l: "Bar", v: "bar" }, { l: "Line", v: "line" }], state.type, (v) => { state.type = v; render(); });
  // click a category in the legend to toggle highlighting it (independent per chart)
  const errPick = (k) => { state.errEmph = state.errEmph === k ? null : k; render(); };
  const warnPick = (k) => { state.warnEmph = state.warnEmph === k ? null : k; render(); };
  const slowPick = (k) => { state.slowEmph = state.slowEmph === k ? null : k; render(); };

  function panel(title, markup, legendItems, emph, withToggle, onPick) {
    const chart = svgBox(markup);
    chart.className = "chart-box" + (onPick ? " interactive" : "");
    // clicking a colored bar/line segment toggles emphasis on that series — same as clicking its legend
    if (onPick) chart.addEventListener("click", (e) => {
      const seg = e.target.closest("[data-seg]");
      if (seg) onPick(seg.getAttribute("data-seg"));
    });
    return h("div", { class: "panel" },
      h("div", { class: "p-head" }, h("span", { class: "p-t" }, title), withToggle && h("span", { class: "p-toggle" }, toggle)),
      chart,
      legendItems && legendEl(legendItems, emph, onPick));
  }

  return h("div", { class: "card graphs" },
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "错误报告"), h("span", { class: "hint" }, "按错误类型分色堆叠 · 点击图例高亮该类型")),
    panel(`${rangeLabel} · 错误按类型分色堆叠`,
      breakdownChart(errChartData(bk, eseries), eseries, { type: state.type, dark: dark(), emphasizeKey: errEmph, graphW, minSlot, h: 240, scrollKey: "err" }),
      eseries, errEmph, true, errPick),
    h("div", { class: "panel-sep" }),
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "警告"), h("span", { class: "hint" }, "retry 兜住 / 无用户影响 · 不计入错误数")),
    panel(`${rangeLabel} · 警告按类型分色堆叠`,
      wseries.length ? breakdownChart(errChartData(bk, wseries), wseries, { type: state.type, dark: dark(), emphasizeKey: warnEmph, graphW, minSlot, h: 200, scrollKey: "warn" })
        : `<div class="empty-mini">本期无警告</div>`,
      wseries.length ? wseries : null, warnEmph, false, wseries.length ? warnPick : null),
    h("div", { class: "panel-sep" }),
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "Slow Stream"), h("span", { class: "hint" }, "按慢速模型分色 · 点击图例高亮")),
    panel(`${rangeLabel} · Slow Stream 按慢速模型分色`,
      models.length ? breakdownChart(slowChartData(bk), models, { type: state.type, dark: dark(), emphasizeKey: state.slowEmph, graphW, minSlot, h: 220, scrollKey: "slow" })
        : `<div class="empty-mini">本期无 Slow Stream</div>`,
      models.length ? models : null, state.slowEmph, models.length > 0, models.length ? slowPick : null),
    h("div", { class: "panel-sep" }),
    h("div", { class: "sub-head" }, h("span", { class: "t" }, "延迟分位"), h("span", { class: "hint" }, "p95 / p99 折线（秒）")),
    panel(`${rangeLabel} · 延迟分位 p95 / p99（秒）`,
      breakdownChart(latChartData(bk), LAT_SERIES, { type: "line", dark: dark(), graphW, minSlot, h: 190, scrollKey: "lat" }), LAT_SERIES, null, false));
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
    latest && h("span", { class: "last" }, "Last run " + stampOf(latest)),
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
  if (!passwordGate()) {
    app().innerHTML = '<div style="padding:48px;text-align:center;color:var(--sub)">口令错误，刷新页面重试。</div>';
    return;
  }
  await loadData();
  renderTopbar();
  renderWithDetail();
  initPush();   // fire-and-forget after first paint

  /* Auto-refresh on return to foreground: an installed iOS PWA resumes from a snapshot without
     reloading, and standalone mode has no address bar / pull-to-refresh — so re-fetch whenever the
     app becomes visible again (also covers tapping a push). Throttled to skip rapid re-fires. */
  let lastRefresh = Date.now();
  async function refreshOnReturn() {
    if (document.visibilityState === "hidden" || Date.now() - lastRefresh < 5000) return;
    lastRefresh = Date.now();
    await loadData();
    renderTopbar();
    renderWithDetail();
  }
  document.addEventListener("visibilitychange", refreshOnReturn);
  window.addEventListener("pageshow", refreshOnReturn);
})();
