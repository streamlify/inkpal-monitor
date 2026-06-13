// charts.js — design tokens + SVG chart builders, ported from the designer's
// monitor-data.jsx / monitor-charts.jsx. Pure functions returning SVG markup
// strings. No framework, no Chart.js. Loaded before app.js; globals below are
// consumed by app.js at render time.

/* ----------------------------- color tokens ----------------------------- */
// Semantic (status) colors — reserved, never reused as category colors.
const SEMANTIC = {
  ok:        { light: "#1f9d57", dark: "#34c177" },
  attention: { light: "#d8443c", dark: "#ff5b52" },
  warn:      { light: "#c47619", dark: "#e8973a" },
  missing:   { light: "#b6bac2", dark: "#52565f" },
};
const sem = (k, dark) => SEMANTIC[k][dark ? "dark" : "light"];

// 7 fixed error-category colors + an "other" catch-all. `match` maps the
// skill's free-form RunRecord category names back to a stable color.
const CATS = [
  { key: "variantD",   name: "Variant D",           color: "#4f86e0", match: /变体\s*d|variant\s*d/i },
  { key: "truncation", name: "Provider truncation",  color: "#8a78d6", match: /硬截断|截断|truncat/i },
  { key: "curly",      name: "Curly quote",          color: "#3fa9bd", match: /curly|弯引号|花引号/i },
  { key: "filter",     name: "Content filter",       color: "#cf83c0", match: /content\s*filter|内容过滤|内容审查|filter/i },
  { key: "empty",      name: "Empty response",       color: "#6c7a93", match: /空响应|empty/i },
  { key: "benign",     name: "Benign short reply",   color: "#c2a04f", match: /良性|短回复|benign/i },
  { key: "storykey",   name: "Story wrong-key",      color: "#dd7059", match: /错键|story.?key|reply.?newsummary/i },
  { key: "other",      name: "Other",                color: "#9aa0aa", match: /.*/ },
];
const catFor = (name) => CATS.find((c) => c.match.test(name || "")) || CATS[CATS.length - 1];

function chartTheme(dark) {
  return dark
    ? { grid: "#34373e", axis: "#8b8f98", label: "#c8ccd4", track: "#2a2c31", missBg: "#26282d" }
    : { grid: "#ececef", axis: "#86868b", label: "#3a3a3c", track: "#f1f1f3", missBg: "#f4f4f6" };
}

function ticks(max, n = 4) {
  const step = max / n || 1;
  return Array.from({ length: n + 1 }, (_, i) => Math.round(step * i));
}
const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

/* ---------------- diagonal-stripe pattern for missing days --------------- */
function missingPattern(id, dark) {
  const c = sem("missing", dark);
  const t = chartTheme(dark);
  return `<defs><pattern id="${id}" width="6" height="6" patternTransform="rotate(45)"
    patternUnits="userSpaceOnUse"><rect width="6" height="6" fill="${t.missBg}"/>
    <line x1="0" y1="0" x2="0" y2="6" stroke="${c}" stroke-width="2"/></pattern></defs>`;
}

/* ----------------------- stacked bar — error trend ----------------------- */
// days: [{ status, totalErr, errs: {catKey: count} }]
function stackedErrorChart(days, dark, w = 660, h = 220) {
  const t = chartTheme(dark);
  const padL = 30, padB = 26, padT = 12, padR = 6;
  const iw = w - padL - padR, ih = h - padT - padB;
  const max = (Math.max(1, ...days.map((d) => (d.status === "missing" ? 0 : d.totalErr)))) * 1.1;
  const bw = iw / Math.max(days.length, 1);
  const barW = Math.min(bw * 0.62, 16);
  const yOf = (v) => padT + ih - (v / max) * ih;
  const pid = dark ? "miss-se-d" : "miss-se-l";
  let svg = `<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" style="display:block">`;
  svg += missingPattern(pid, dark);
  ticks(Math.ceil(max / 10) * 10, 4).forEach((v) => {
    svg += `<line x1="${padL}" x2="${w - padR}" y1="${yOf(v)}" y2="${yOf(v)}" stroke="${t.grid}"/>`;
    svg += `<text x="${padL - 6}" y="${yOf(v) + 3.5}" text-anchor="end" font-size="9.5" fill="${t.axis}">${v}</text>`;
  });
  days.forEach((d, i) => {
    const cx = padL + bw * i + bw / 2;
    if (d.status === "missing" || d.status === "partial") {
      svg += `<rect x="${cx - barW / 2}" y="${padT + ih - 16}" width="${barW}" height="16" rx="2"
        fill="url(#${pid})" stroke="${sem("missing", dark)}" stroke-width="0.75"/>`;
      if (d.status === "missing") return;
    }
    let acc = 0;
    CATS.forEach((c, ci) => {
      const v = d.errs[c.key] || 0;
      if (!v) return;
      const segH = (v / max) * ih;
      const y = padT + ih - acc - segH;
      acc += segH;
      const rx = ci === CATS.length - 1 ? 2 : 0;
      svg += `<rect x="${cx - barW / 2}" y="${y}" width="${barW}" height="${Math.max(segH, 0)}" rx="${rx}" fill="${c.color}"/>`;
    });
  });
  days.forEach((d, i) => {
    if (i % 6 === 0) {
      svg += `<text x="${padL + bw * i + bw / 2}" y="${h - 9}" text-anchor="middle" font-size="9" fill="${t.axis}">${esc(d.dateStr.slice(5))}</text>`;
    }
  });
  return svg + "</svg>";
}

/* ------------------- latency lines + slow-stream bars -------------------- */
// days: [{ latency: {p50, p95, p99, slow} }]
function latencyChart(days, dark, w = 410, h = 200) {
  const t = chartTheme(dark);
  const padL = 34, padB = 26, padT = 12, padR = 30;
  const iw = w - padL - padR, ih = h - padT - padB;
  const maxS = 170, maxSlow = Math.max(1, ...days.map((d) => (d.latency ? d.latency.slow : 0))) * 1.15;
  const sc = (v) => Math.sqrt(Math.max(v, 0) / maxS);
  const yOf = (v) => padT + ih - sc(v) * ih;
  const ySlow = (v) => padT + ih - (v / maxSlow) * ih;
  const xOf = (i) => padL + (iw / Math.max(days.length - 1, 1)) * i;
  const series = [
    { key: "p99", color: dark ? "#ff7d6e" : "#e0584c" },
    { key: "p95", color: dark ? "#e8973a" : "#c47619" },
    { key: "p50", color: dark ? "#5fb0ff" : "#2f7fe0" },
  ];
  // missing-data days (latency null) break the line — a gap, never a zero
  const path = (key) => {
    let started = false, out = "";
    days.forEach((d, i) => {
      if (!d.latency) { started = false; return; }
      out += `${started ? "L" : "M"}${xOf(i).toFixed(1)} ${yOf(d.latency[key]).toFixed(1)} `;
      started = true;
    });
    return out.trim();
  };
  const bw = iw / Math.max(days.length, 1);
  let svg = `<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" style="display:block">`;
  [0, 5, 30, 90, 150].forEach((v) => {
    svg += `<line x1="${padL}" x2="${w - padR}" y1="${yOf(v)}" y2="${yOf(v)}" stroke="${t.grid}"/>`;
    svg += `<text x="${padL - 6}" y="${yOf(v) + 3.5}" text-anchor="end" font-size="9.5" fill="${t.axis}">${v}</text>`;
  });
  days.forEach((d, i) => {
    if (!d.latency) return;
    const yb = ySlow(d.latency.slow);
    svg += `<rect x="${xOf(i) - bw * 0.28}" y="${yb}" width="${bw * 0.56}" height="${Math.max(padT + ih - yb, 0)}" rx="1.5" fill="${dark ? "#3a3d44" : "#e7e7ea"}"/>`;
  });
  series.forEach((s) => {
    svg += `<path d="${path(s.key)}" fill="none" stroke="${s.color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
  });
  svg += `<text x="${w - padR + 4}" y="${padT + 6}" font-size="9" fill="${t.axis}">Slow</text>`;
  svg += `<text x="${w - padR + 4}" y="${padT + 16}" font-size="9" fill="${t.axis}">Stream</text>`;
  return svg + "</svg>";
}

/* ----------------------- multi-line — GA4 families ----------------------- */
// days: [{ ga4fam: {famKey: count} }], series: [{key,label,color}]
function ga4LineChart(days, series, dark, w = 410, h = 196) {
  const t = chartTheme(dark);
  const padL = 30, padB = 26, padT = 12, padR = 6;
  const iw = w - padL - padR, ih = h - padT - padB;
  const valOf = (d, key) => (d.ga4fam && d.ga4fam[key] != null ? d.ga4fam[key] : null);
  const max = Math.max(1, ...days.flatMap((d) => series.map((s) => valOf(d, s.key) || 0))) * 1.15;
  const xOf = (i) => padL + (iw / Math.max(days.length - 1, 1)) * i;
  const yOf = (v) => padT + ih - (v / max) * ih;
  const path = (key) => {
    const pts = days.map((d, i) => { const v = valOf(d, key); return v == null ? null : `${xOf(i).toFixed(1)} ${yOf(v).toFixed(1)}`; });
    let started = false, out = "";
    pts.forEach((p) => { if (p == null) { started = false; return; } out += `${started ? "L" : "M"}${p} `; started = true; });
    return out.trim();
  };
  let svg = `<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" style="display:block">`;
  ticks(Math.ceil(max / 10) * 10, 3).forEach((v) => {
    svg += `<line x1="${padL}" x2="${w - padR}" y1="${yOf(v)}" y2="${yOf(v)}" stroke="${t.grid}"/>`;
    svg += `<text x="${padL - 6}" y="${yOf(v) + 3.5}" text-anchor="end" font-size="9.5" fill="${t.axis}">${v}</text>`;
  });
  series.forEach((s) => {
    svg += `<path d="${path(s.key)}" fill="none" stroke="${s.color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
  });
  return svg + "</svg>";
}

/* -------------------- horizontal bars — first-char buckets --------------- */
// buckets: [{label, pct}]
function hbarBuckets(buckets, dark, w = 410, accent = "#4f86e0") {
  const t = chartTheme(dark);
  const rowH = 30, labelW = 64, padR = 40;
  const h = buckets.length * rowH + 8;
  const bw = w - labelW - padR;
  let svg = `<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" style="display:block">`;
  buckets.forEach((b, i) => {
    const y = i * rowH + 6;
    const len = (Math.min(b.pct, 100) / 100) * bw;
    svg += `<text x="${labelW - 8}" y="${y + rowH / 2 - 1}" text-anchor="end" font-size="11" fill="${t.label}">${esc(b.label)}</text>`;
    svg += `<rect x="${labelW}" y="${y}" width="${bw}" height="${rowH - 12}" rx="4" fill="${t.track}"/>`;
    svg += `<rect x="${labelW}" y="${y}" width="${len}" height="${rowH - 12}" rx="4" fill="${accent}"/>`;
    svg += `<text x="${labelW + len + 6}" y="${y + (rowH - 12) / 2 + 3.5}" font-size="10.5" fill="${t.axis}">${b.pct}%</text>`;
  });
  return svg + "</svg>";
}

/* ------------------------- multi-line — fixer health --------------------- */
// days: [{ fixers: {unescaped, curly, passthrough} }]
function fixerChart(days, dark, w = 660, h = 120) {
  const t = chartTheme(dark);
  const padL = 30, padB = 18, padT = 10, padR = 6;
  const iw = w - padL - padR, ih = h - padT - padB;
  const series = [
    { key: "unescaped", color: "#4f86e0" },
    { key: "curly", color: "#3fa9bd" },
    { key: "passthrough", color: dark ? "#5a5e68" : "#c4c7cf" },
  ];
  const max = Math.max(1, ...days.flatMap((d) => series.map((s) => (d.fixers ? d.fixers[s.key] || 0 : 0)))) * 1.1;
  const xOf = (i) => padL + (iw / Math.max(days.length - 1, 1)) * i;
  const yOf = (v) => padT + ih - (v / max) * ih;
  // missing-data days (fixers null) break the line — a gap, never a zero
  const path = (key) => {
    let started = false, out = "";
    days.forEach((d, i) => {
      if (!d.fixers) { started = false; return; }
      out += `${started ? "L" : "M"}${xOf(i).toFixed(1)} ${yOf(d.fixers[key] || 0).toFixed(1)} `;
      started = true;
    });
    return out.trim();
  };
  let svg = `<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" style="display:block">`;
  svg += `<line x1="${padL}" x2="${w - padR}" y1="${padT + ih}" y2="${padT + ih}" stroke="${t.grid}"/>`;
  series.forEach((s) => {
    svg += `<path d="${path(s.key)}" fill="none" stroke="${s.color}" stroke-width="1.75" stroke-linejoin="round" stroke-linecap="round"/>`;
  });
  return svg + "</svg>";
}
