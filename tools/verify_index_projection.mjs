// Guards the payload split: /index must render the dashboard exactly as the full /runs records did.
//
//   node tools/verify_index_projection.mjs [runs.json]
//
// Part 1 needs real records (defaults to fetching /runs.json from web/firebase-config.js). It feeds
// the full records and their RunStore.indexRecord projections through app.js's own chart functions
// and requires byte-identical output — the check that would have caught the dropped zero-count lane.
// Part 2 drives loadData/loadDetail against a mocked fetch: refresh races, stale detail responses,
// and the three-way empty/failed/first-run split.
//
// Ceiling: both parts slice functions out of app.js by source markers rather than importing them —
// app.js is a plain script with no module boundary. Editing the marker comments breaks extraction,
// which surfaces as a thrown error here, not a silent pass.
import fs from 'fs';
import { execFileSync } from 'child_process';

const ROOT = new URL('..', import.meta.url).pathname;
const read = (p) => fs.readFileSync(ROOT + p, 'utf8');
const slice = (s, a, b) => {
  const i = s.indexOf(a), j = s.indexOf(b);
  if (i < 0 || j < 0) throw new Error(`app.js marker missing: ${i < 0 ? a : b}`);
  return s.slice(i, j);
};
const app = read('web/app.js'), charts = read('web/charts.js');
let pass = 0, fail = 0;
const t = async (name, fn) => {
  try { await fn(); console.log('  PASS', name); pass++; }
  catch (e) { console.log('  FAIL', name, '—', e.message); fail++; }
};
const eq = (a, b, m) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`);
};

/* -------- part 1: the projection renders identically -------- */
const chartFns = new Function('state',
  charts.slice(0, charts.indexOf('function chartTheme')) + '\n' +
  slice(app, 'const sortedRuns', '/* ------------------------------- UI atoms') + '\n' +
  'return { buckets, modelSeries, extraColorMap, errSeriesActive, errChartData, slowChartData, runStats };');

function snapshot(runs) {
  const m = chartFns({ runs }), out = {};
  for (const range of ['1D', '7D', '30D']) {
    const bk = m.buckets(range), inView = bk.flatMap((b) => b.runs);
    out[range] = {
      labels: bk.map((b) => b.label),
      err: m.errSeriesActive(inView, 'error').map((s) => s.key + '|' + s.color),
      warn: m.errSeriesActive(inView, 'warning').map((s) => s.key + '|' + s.color),
      errData: m.errChartData(bk, m.errSeriesActive(inView, 'error')),
      slowData: m.slowChartData(bk),
    };
  }
  out.models = m.modelSeries().map((s) => s.key + '|' + s.color);
  out.extraColors = m.extraColorMap();
  return out;
}

function project(runsPath) {
  const dir = fs.mkdtempSync('/tmp/idxproj-');
  fs.writeFileSync(dir + '/main.swift', `
import Foundation
let all = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [String: Any]
var idx: [String: Any] = [:]
for (k, v) in all {
    guard let rec = try? JSONSerialization.data(withJSONObject: v),
          let p = RunStore.indexRecord(from: rec) else { continue }
    idx[k] = try! JSONSerialization.jsonObject(with: p)
}
try! JSONSerialization.data(withJSONObject: idx).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
`);
  execFileSync('swiftc', ['-O', '-o', dir + '/p', ROOT + 'Sources/MonitorCore/RunStore.swift', dir + '/main.swift']);
  execFileSync(dir + '/p', [runsPath, dir + '/idx.json']);
  const out = JSON.parse(fs.readFileSync(dir + '/idx.json', 'utf8'));
  fs.rmSync(dir, { recursive: true, force: true });
  return out;
}

let runsPath = process.argv[2];
if (!runsPath) {
  const db = (read('web/firebase-config.js').match(/databaseURL:\s*"([^"]+)"/) || [])[1];
  if (!db) { console.log('no databaseURL and no runs.json argument — skipping part 1'); }
  else {
    runsPath = fs.mkdtempSync('/tmp/idxproj-') + '/runs.json';
    execFileSync('curl', ['-fsS', db.replace(/\/$/, '') + '/runs.json', '-o', runsPath]);
  }
}
if (runsPath) {
  console.log('projection equivalence (real records):');
  const full = JSON.parse(fs.readFileSync(runsPath, 'utf8'));
  const idx = project(runsPath);
  const fullArr = Object.values(full), idxArr = Object.values(idx);
  await t(`record count preserved (${fullArr.length})`, () => eq(idxArr.length, fullArr.length, 'count'));
  await t('charts, legends and colours identical', () => eq(snapshot(idxArr), snapshot(fullArr), 'snapshot'));
  await t('run-card stats identical', () => {
    const a = chartFns({ runs: fullArr }), b = chartFns({ runs: idxArr });
    const byId = Object.fromEntries(fullArr.map((r) => [r.id, r]));
    for (const r of idxArr) eq(b.runStats(r), a.runStats(byId[r.id]), `runStats ${r.id}`);
  });
  const bytes = (o) => Buffer.byteLength(JSON.stringify(o));
  console.log(`  /runs ${(bytes(full) / 1048576).toFixed(2)} MB → /index ${(bytes(idx) / 1048576).toFixed(2)} MB`);
}

/* -------- part 2: load/refresh/detail behaviour -------- */
const dataLoad = slice(app, '/* ------------------------------- data load', '/* ------------------------ access gate');
const stateDecl = app.match(/^const state = .*$/m)[0];
let fetchImpl;
const build = (hostname = 'inkpal-monitor.web.app') => new Function('self', 'fetch', 'sampleRuns', 'location',
  stateDecl + '\n' + dataLoad + '\nreturn { state, loadData, loadDetail, hasDetail };')(
  { INKPAL_CONFIG: { firebase: { databaseURL: 'https://db.test' } } },
  (...a) => fetchImpl(...a), () => [{ id: 'SAMPLE' }], { hostname });
const local = () => build('127.0.0.1');
const ok = (o) => ({ ok: true, json: async () => o });
const down = () => { throw new Error('offline'); };

console.log('load / refresh / detail:');
await t('remote page reads the cloud index → source live', async () => {
  const m = build(); fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down();
  await m.loadData(); eq(m.state.source, 'live', 'source'); eq(m.state.detailBase, 'https://db.test/runs/', 'detailBase');
});
await t('loopback page prefers the local index and never touches the cloud', async () => {
  const m = local(); const seen = [];
  fetchImpl = async (u) => { seen.push(u); return u === '/api/index.json' ? ok([{ id: 'a' }]) : down(); };
  await m.loadData();
  eq(m.state.source, 'local', 'source'); eq(m.state.detailBase, '/api/runs/', 'detailBase');
  eq(seen.some((u) => u.startsWith('https://db.test')), false, 'no cloud request');
});
await t('loopback detail goes to the local route', async () => {
  const m = local(); const seen = [];
  fetchImpl = async (u) => { seen.push(u); if (u === '/api/index.json') return ok([{ id: 'a' }]);
                             if (u === '/api/runs/a.json') return ok({ id: 'a', comparisonNote: 'n' }); return down(); };
  await m.loadData(); eq(await m.loadDetail('a'), true, 'loaded');
  eq(m.state.runs[0].comparisonNote, 'n', 'merged');
  eq(seen.includes('/api/runs/a.json'), true, 'local detail route used');
});
await t('remote page never probes the loopback route', async () => {
  const m = build(); const seen = [];
  fetchImpl = async (u) => { seen.push(u); return u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down(); };
  await m.loadData(); eq(seen.some((u) => u.startsWith('/api/')), false, 'no /api probe');
});
await t('local index empty → falls through to the cloud', async () => {
  const m = local();
  fetchImpl = async (u) => u === '/api/index.json' ? ok([]) : (u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down());
  await m.loadData(); eq(m.state.source, 'live', 'source');
});
await t('everything down but /api/runs.json → full records, no detail fetch', async () => {
  const m = build(); fetchImpl = async (u) => u.includes('/api/runs.json') ? ok([{ id: 'x' }]) : down();
  await m.loadData();
  eq(m.state.source, 'local', 'source'); eq(m.state.detailBase, null, 'detailBase');
  eq(await m.loadDetail('x'), false, 'no detail fetch attempted');
  eq(m.hasDetail({ id: 'x' }), true, 'full records count as detailed');
});
await t('nothing anywhere on first load → sample', async () => {
  const m = build(); fetchImpl = down; await m.loadData(); eq(m.state.source, 'sample', 'source');
});
for (const [label, first] of [['live', (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down()],
                              ['local', (u) => u.includes('/api/runs.json') ? ok([{ id: 'a' }]) : down()]]) {
  await t(`failed refresh keeps ${label} data instead of falling back to samples`, async () => {
    const m = build(); fetchImpl = async (u) => first(u); await m.loadData();
    fetchImpl = down; await m.loadData();
    eq(m.state.source, label, 'source'); eq(m.state.runs.map((r) => r.id), ['a'], 'runs');
  });
}
await t('empty index {} does not wipe loaded runs', async () => {
  const m = build(); fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down();
  await m.loadData();
  fetchImpl = async (u) => u.includes('/index.json') ? ok({}) : down();
  await m.loadData(); eq(m.state.runs.map((r) => r.id), ['a'], 'runs');
});
await t('detail merge fills prose and real attentionItems override attnCount', async () => {
  const m = build();
  fetchImpl = async (u) => u.includes('/index.json')
    ? ok({ a: { id: 'a', attnCount: 2, errorCategories: [{ key: 'e', count: 1 }] } }) : down();
  await m.loadData();
  fetchImpl = async (u) => u.includes('/runs/a.json')
    ? ok({ id: 'a', attentionItems: ['one'], comparisonNote: 'n', errorCategories: [{ key: 'e', count: 1, userImpact: 'u' }] }) : down();
  eq(await m.loadDetail('a'), true, 'loaded');
  const r = m.state.runs[0];
  eq(r.comparisonNote, 'n', 'prose'); eq(r.errorCategories[0].userImpact, 'u', 'category detail');
  eq(chartFns({ runs: [r] }).runStats(r).attn, 1, 'attn uses the loaded array, not the stale count');
});
await t('repeated selection issues one request', async () => {
  const m = build(); let n = 0;
  fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : (n++, ok({ id: 'a' }));
  await m.loadData(); await m.loadDetail('a'); await m.loadDetail('a'); eq(n, 1, 'requests');
});
await t('failed detail can be retried', async () => {
  const m = build(); fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down();
  await m.loadData(); eq(await m.loadDetail('a'), false, 'first');
  fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : ok({ id: 'a', comparisonNote: 'y' });
  eq(await m.loadDetail('a'), true, 'retry');
});
await t('detail landing after a refresh is discarded', async () => {
  const m = build();
  fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a', v: 1 } }) : down();
  await m.loadData();
  let release; const gate = new Promise((r) => (release = r));
  fetchImpl = async (u) => {
    if (u.includes('/runs/a.json')) { await gate; return ok({ id: 'a', v: 'STALE', comparisonNote: 'old' }); }
    return ok({ a: { id: 'a', v: 2 } });
  };
  const p = m.loadDetail('a');
  await m.loadData();
  release();
  eq(await p, false, 'discarded');
  eq(m.state.runs[0].v, 2, 'fresh record intact');
  eq(m.state.runs[0].comparisonNote, undefined, 'stale detail not merged');
});
await t('in-flight remote detail never lands on local records', async () => {
  const m = build();
  fetchImpl = async (u) => u.includes('/index.json') ? ok({ a: { id: 'a' } }) : down();
  await m.loadData();
  let release; const gate = new Promise((r) => (release = r));
  fetchImpl = async (u) => {
    if (u.includes('/runs/a.json')) { await gate; return ok({ id: 'a', comparisonNote: 'remote' }); }
    if (u.includes('/index.json')) throw new Error('down');
    return ok([{ id: 'a', comparisonNote: 'local-full' }]);
  };
  const p = m.loadDetail('a');
  await m.loadData();
  release(); await p;
  eq(m.state.source, 'local', 'source');
  eq(m.state.runs[0].comparisonNote, 'local-full', 'local record untouched');
});

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
