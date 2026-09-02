// charts.js — design tokens + SVG chart builders for the S4 merged report,
// ported from the designer's monitor-data.jsx / monitor-report.jsx. Pure
// functions returning SVG/HTML markup strings. No framework, no Chart.js.
// Loaded before app.js; globals below are consumed by app.js at render time.

/* ----------------------------- color tokens ----------------------------- */
// Semantic (status) colors — reserved, never reused as category colors.
const SEMANTIC = {
  ok:        { light: "#1f9d57", dark: "#34c177" },
  attention: { light: "#d8443c", dark: "#ff5b52" },
  warn:      { light: "#c47619", dark: "#e8973a" },
  missing:   { light: "#b6bac2", dark: "#52565f" },
};
const sem = (k, dark) => (SEMANTIC[k] || SEMANTIC.ok)[dark ? "dark" : "light"];

// Canonical error-category taxonomy + an "other" catch-all. `match` consolidates
// the skill's RunRecord category names — and ALL the near-synonym variants in
// historical records — back to ONE stable key/color per family (e.g. "fallback 触发",
// "Provider 限流429", "Provider rate limit" all collapse to `failover`). Order is
// specific→general: the first matching rule wins, so list narrow signatures first.
// failover sits LAST among real buckets on purpose: many names mention "fallback 兜住" as the
// recovery path while the real root cause is filter/empty/truncation — let those match first, so
// `failover` only captures names that are PRIMARILY about rate-limit / provider failover.
const CATS = [
  { key: "variantD",   name: "变体 D",            color: "#4f86e0", match: /变体\s*d|variant\s*d/i },
  { key: "storykey",   name: "story 错键/字段错位", color: "#dd7059", match: /错键|键错位|错位|story.?key|wrong.?key|reply.?newsummary|必填空|必需字段空|字段空|缺必填|reply\s*[空缺]|缺对白|description|roleplay\s*reply/i },
  { key: "stamp",      name: "时钟漂移 stamp",     color: "#7a6fd0", match: /invalid[\s_]*stamp|时钟漂移/i, sev: "warning" },
  { key: "cb",         name: "CB 降权/候选不足",   color: "#a85f7a", match: /\bcb\b|断路|降权|候选全低|低于阈值/i },
  { key: "loop",       name: "degenerate loop",   color: "#3fae8f", match: /degenerate\s*loop|死循环/i },
  { key: "ctxlimit",   name: "上下文超限",         color: "#5f93a8", match: /上下文超限|context.*limit|token\s*上限|超长/i },
  { key: "truncation", name: "Provider 硬截断",    color: "#8a78d6", match: /硬截断|截断|truncat/i },
  { key: "curly",      name: "Curly quote",       color: "#3fa9bd", match: /curly|弯引号|花引号/i },
  { key: "malformed",  name: "JSON 结构损坏",      color: "#8f8a3f", match: /未转义|结构损坏|结构破坏|无引号\s*key|裸引号|缺冒号|裸文本|unescaped|控制字符/i },
  { key: "filter",     name: "Content filter",     color: "#cf83c0", match: /content\s*filter|内容过滤|内容审查|filter/i, sev: "warning" },
  { key: "oversize",   name: "Oversize 降级",      color: "#2f6f8f", match: /oversize|超限降级|降级到\s*pro.?free/i },
  // BEFORE `empty` on purpose: any rewording toward "空 JSON（empty JSON）" must not
  // get swallowed by the broader 空响应/empty rule below.
  { key: "emptyJson",  name: "空 JSON 上屏",       color: "#7d3b2e", match: /空\s*json|裸\s*json|empty\s*json/i },
  { key: "empty",      name: "空响应",             color: "#6c7a93", match: /空响应|empty/i, sev: "warning" },
  // BEFORE `benign`: 元对话 is split out of the same Short Story Completion log, and
  // any rewording toward "元对话短回复" must not be swallowed by the 短回复 rule below.
  { key: "metatalk",   name: "元对话",             color: "#c9524e", match: /元对话|meta.?talk|反问用户/i },
  { key: "benign",     name: "良性短回复",         color: "#c2a04f", match: /良性|短回复|benign/i, sev: "warning" },
  { key: "failover",   name: "限流 / fallback",   color: "#e0954a", match: /fallback|限流|rate\s*limit|429/i, sev: "warning" },
  { key: "other",      name: "其他",               color: "#9aa0aa", match: /.*/ },
];
const ERR_CATS = CATS.slice(0, CATS.length - 1);   // the real categories (no "other")
const catFor = (name) => CATS.find((c) => c.match.test(name || "")) || CATS[CATS.length - 1];
const CAT_BY_KEY = CATS.reduce((m, c) => ((m[c.key] = c), m), {});
// Resolve a RunRecord errorCategory to its canonical entry. `key` (written by
// analyze_hourly.py) is authoritative and order-independent; the regex table above
// stays as the fallback that keeps ~280 historical free-text names — written before
// `key` existed — collapsing into the right family.
const catForEntry = (entry) =>
  (entry && CAT_BY_KEY[entry.key]) || catFor(entry && entry.name);
// the record's own field wins (written by analyze_hourly.py); CATS `sev` is the fallback for
// records written before the field existed.
const sevOf = (entry) => (entry && entry.severity) || catForEntry(entry).sev || "error";

// Slow Stream by-model palette — assigned to distinct model names in window order.
const MODEL_PALETTE = ["#dd7059", "#4f86e0", "#8a78d6", "#3fa9bd", "#c2a04f", "#cf83c0", "#6c7a93", "#9aa0ac"];
// palette for error categories the skill emits that don't map to one of the 7 fixed ones — shown by
// their real name (never lumped into a vague "其他"). Kept distinct from the 7 fixed colors above.
const EXTRA_PALETTE = ["#5b6ee1", "#d98c5f", "#3fae8f", "#c46fb0", "#8f8a3f", "#7a6fd0", "#cf8a4a", "#5f93a8", "#a85f7a", "#6f9e5f"];

function chartTheme(dark) {
  return dark
    ? { grid: "#34373e", axis: "#8b8f98", label: "#c8ccd4" }
    : { grid: "#ececef", axis: "#86868b", label: "#3a3a3c" };
}

const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const escAttr = (s) => String(s).replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");

function niceTicks(max, n = 4) {
  if (max <= 0) return [0, 1];
  const raw = max / n;
  const mag = Math.pow(10, Math.floor(Math.log10(raw)));
  const norm = raw / mag;
  const step = (norm <= 1 ? 1 : norm <= 2 ? 2 : norm <= 5 ? 5 : 10) * mag;
  // round the top tick UP to a multiple of step so the axis always covers the data max
  // (otherwise a spike above the last tick renders with negative y and overflows the plot)
  const top = Math.ceil(max / step) * step;
  const out = [];
  for (let v = 0; v <= top + step * 0.001; v += step) out.push(Math.round(v * 10) / 10);
  return out;
}

/* ----------- stacked breakdown chart (fixed y-axis + h-scroll plot) ------ */
// data: [{label, segs:{seriesKey: value}}]; series: [{key,name,color}]
// type "bar" → stacked bars; "line" → one line per series (percentiles).
function breakdownChart(data, series, opts) {
  const { type = "bar", dark = false, emphasizeKey = null, graphW = 800, h = 240, minSlot = 0, scrollKey = "" } = opts || {};
  const t = chartTheme(dark);
  const axisW = 42, padT = 14, padB = 30, ih = h - padT - padB;
  const totals = data.map((d) => series.reduce((a, s) => a + (d.segs[s.key] || 0), 0));
  const indivMax = Math.max(...data.flatMap((d) => series.map((s) => d.segs[s.key] || 0)), 1);
  const rawMax = type === "line" ? indivMax : Math.max(...totals, 1);
  const tk = niceTicks(rawMax, 4);
  const max = tk[tk.length - 1] || 1;
  const yOf = (v) => padT + ih - (v / max) * ih;
  const n = Math.max(data.length, 1);
  const plotW = Math.max(graphW - axisW, minSlot * n);
  const slot = plotW / n;
  const xc = (i) => slot * i + slot / 2;
  const barW = Math.min(slot * 0.64, 30);
  const labelEvery = n > 16 ? 3 : n > 10 ? 2 : 1;
  const opOf = (k) => (!emphasizeKey || emphasizeKey === k) ? 1 : (dark ? 0.22 : 0.18);

  let axisSvg = `<svg width="${axisW}" height="${h}" style="flex-shrink:0">`;
  tk.forEach((v) => { axisSvg += `<text x="${axisW - 6}" y="${(yOf(v) + 3.5).toFixed(1)}" text-anchor="end" font-size="10" fill="${t.axis}">${v}</text>`; });
  axisSvg += `</svg>`;

  let plot = `<svg width="${plotW.toFixed(0)}" height="${h}" style="display:block">`;
  tk.forEach((v) => { plot += `<line x1="0" x2="${plotW.toFixed(0)}" y1="${yOf(v).toFixed(1)}" y2="${yOf(v).toFixed(1)}" stroke="${t.grid}" stroke-width="1"/>`; });
  if (type === "bar") {
    data.forEach((d, i) => {
      let acc = 0;
      series.forEach((s, si) => {
        const v = d.segs[s.key] || 0;
        if (v <= 0) return;
        const segH = (v / max) * ih;
        const y = padT + ih - acc - segH;
        acc += segH;
        const topCap = !series.slice(si + 1).some((ss) => (d.segs[ss.key] || 0) > 0);
        plot += `<rect x="${(xc(i) - barW / 2).toFixed(1)}" y="${y.toFixed(1)}" width="${barW.toFixed(1)}" height="${Math.max(segH, 0).toFixed(1)}" rx="${topCap ? 3 : 0}" fill="${s.color}" opacity="${opOf(s.key)}" data-seg="${escAttr(s.key)}"/>`;
      });
    });
  } else {
    series.forEach((s) => {
      // null/missing → break the line (a gap, never a drop-to-zero) for partial-data points
      let started = false, dd = "";
      data.forEach((d, i) => {
        const v = d.segs[s.key];
        if (v == null) { started = false; return; }
        dd += `${started ? "L" : "M"}${xc(i).toFixed(1)} ${yOf(v).toFixed(1)} `;
        started = true;
      });
      plot += `<path d="${dd.trim()}" fill="none" stroke="${s.color}" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round" opacity="${opOf(s.key)}" data-seg="${escAttr(s.key)}"/>`;
    });
  }
  data.forEach((d, i) => { if (i % labelEvery === 0) plot += `<text x="${xc(i).toFixed(1)}" y="${h - 9}" text-anchor="middle" font-size="9.5" fill="${t.axis}">${esc(d.label)}</text>`; });
  plot += `</svg>`;

  return `<div style="display:flex">${axisSvg}<div class="plot-scroll" data-scrollkey="${scrollKey}" style="overflow-x:auto;flex:1;padding-bottom:2px">${plot}</div></div>`;
}

/* ------------------------------- sparkline ------------------------------- */
function sparklineSVG(data, color, w = 158, hh = 26) {
  const max = Math.max(...data, 1);
  const xOf = (i) => (w / Math.max(data.length - 1, 1)) * i;
  const yOf = (v) => hh - 2 - (v / max) * (hh - 4);
  const d = data.map((v, i) => `${i ? "L" : "M"}${xOf(i).toFixed(1)} ${yOf(v).toFixed(1)}`).join(" ");
  return `<svg width="${w}" height="${hh}" style="display:block">`
    + `<path d="${d} L${w} ${hh} L0 ${hh} Z" fill="${color}" opacity="0.1"/>`
    + `<path d="${d}" fill="none" stroke="${color}" stroke-width="1.6" stroke-linejoin="round" stroke-linecap="round"/></svg>`;
}
