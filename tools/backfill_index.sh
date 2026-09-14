#!/usr/bin/env bash
# One-time migration: build /index from the records already in /runs.
#
# /index is a projection of /runs, so /runs is the only valid source — a record that never reached
# the cloud has no detail to fetch and must not appear in the index. The projection itself comes from
# RunStore.indexRecord, compiled from source here rather than reimplemented, so the backfill and the
# publisher can never drift apart.
#
# Run AFTER deploying the publisher that writes /index, otherwise records published in between are
# indexed by nobody. Only ids MISSING from /index are written: an id the live publisher indexed while
# this was running is left alone, so a stale snapshot can never overwrite a fresher index. That also
# makes re-running safe and cheap — a second run has nothing left to do.
set -euo pipefail
cd "$(dirname "$0")/.."

# same UserDefaults the app's Settings writes — the RTDB-writing service account is not
# Defaults.gcloudAccount (that one is for log access only)
app_setting() { defaults read dev.bonan.InkPalMonitor "$1" 2>/dev/null || true; }
DB="${DB_URL:-$(app_setting databaseURL)}"
ACCOUNT="${SA_ACCOUNT:-$(app_setting serviceAccountEmail)}"
BATCH="${BATCH:-200}"
[ -n "$DB" ] || { echo "no databaseURL — set DB_URL"; exit 1; }
[ -n "$ACCOUNT" ] || { echo "no service account — set SA_ACCOUNT"; exit 1; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

cat > "$work/main.swift" <<'SWIFT'
import Foundation
func load(_ p: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: p)))) as? [String: Any] ?? [:]
}
let all = load(CommandLine.arguments[1])
let have = Set(load(CommandLine.arguments[2]).keys)      // /index?shallow=true
let batch = Int(CommandLine.arguments[3])!
let outDir = CommandLine.arguments[4]
var out: [[String: Any]] = [], cur: [String: Any] = [:]
var skipped: [String] = []
for id in all.keys.sorted() where !have.contains(id) {
    guard let rec = try? JSONSerialization.data(withJSONObject: all[id]!),
          let p = RunStore.indexRecord(from: rec),
          let obj = try? JSONSerialization.jsonObject(with: p) else { skipped.append(id); continue }
    cur[id] = obj
    if cur.count == batch { out.append(cur); cur = [:] }
}
// a record with no usable id can never be indexed; name it so the check below does not treat it as
// an unfinished backfill and fail on every future run
try! JSONSerialization.data(withJSONObject: skipped)
    .write(to: URL(fileURLWithPath: outDir + "/skipped.json"))
if !cur.isEmpty { out.append(cur) }
for (i, b) in out.enumerated() {
    try! JSONSerialization.data(withJSONObject: b)
        .write(to: URL(fileURLWithPath: outDir + "/batch-\(i).json"))
}
FileHandle.standardError.write(
    "runs \(all.count), already indexed \(have.count), to write \(out.reduce(0) { $0 + $1.count }) in \(out.count) batches, unprojectable \(skipped.count)\n"
        .data(using: .utf8)!)
SWIFT

echo "==> compiling projection from Sources/MonitorCore/RunStore.swift"
swiftc -O -o "$work/project" Sources/MonitorCore/RunStore.swift "$work/main.swift"

echo "==> reading $DB/runs.json + existing /index keys"
curl -fsS "$DB/runs.json" -o "$work/runs.json"
curl -fsS "$DB/index.json?shallow=true" -o "$work/have.json"
"$work/project" "$work/runs.json" "$work/have.json" "$BATCH" "$work"

# the token goes in a curl config file inside the 0700 temp dir, never in argv or the URL, where
# any process listing (and any proxy log keyed on full URLs) would pick it up
umask 077
printf 'header = "Authorization: Bearer %s"\n' \
  "$(gcloud auth print-access-token --account="$ACCOUNT" \
      --scopes=https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/firebase.database)" \
  > "$work/auth"

shopt -s nullglob
for f in "$work"/batch-*.json; do
  echo "==> PATCH /index.json  ($(basename "$f"), $(wc -c <"$f") bytes)"
  curl -fsS -K "$work/auth" -X PATCH "$DB/index.json?print=silent" \
    -H 'Content-Type: application/json' --data-binary "@$f" >/dev/null
done

echo "==> verifying"
curl -fsS "$DB/index.json?shallow=true" -o "$work/keys.json"
python3 - "$work/runs.json" "$work/keys.json" "$work/skipped.json" <<'PY'
import json, sys
runs = json.load(open(sys.argv[1])); idx = json.load(open(sys.argv[2])) or {}
skipped = set(json.load(open(sys.argv[3])))
missing = sorted(set(runs) - set(idx) - skipped); orphan = sorted(set(idx) - set(runs))
print(f"/runs {len(runs)}  /index {len(idx)}  missing {len(missing)}  orphan {len(orphan)}  unprojectable {len(skipped)}")
for label, ids in (("missing", missing), ("orphan", orphan), ("unprojectable", sorted(skipped))):
    if ids: print(f"  {label}:", ", ".join(ids[:10]), "..." if len(ids) > 10 else "")
sys.exit(1 if missing else 0)
PY
echo "==> done"
