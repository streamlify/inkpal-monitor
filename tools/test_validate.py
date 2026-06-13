import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from validate_run import validate, load_schema

SCHEMA = load_schema()


def errs(inst):
    e = []
    validate(inst, SCHEMA, "$", e)
    return e


VALID = {
    "id": "2026-06-13T1203", "schemaVersion": 1, "startedAt": "2026-06-13T02:03:00Z",
    "window": {"startUTC": "2026-06-12T02:03:00Z", "endUTC": "2026-06-13T02:03:00Z", "hours": 24},
    "trigger": "scheduled", "revision": "inkpal-oct20-00187-abc", "status": "ok",
    "errorCategories": [{"name": "变体 D（转义终结符）", "count": 4, "ratePerHour": 0.17,
                         "trend": "flat", "userImpact": "尾部乱码或回退原始 JSON",
                         "verdict": "stable_acceptable"}],
    "attentionItems": [],
    "latency": {"p50s": 6.1, "p95s": 42.0, "p99s": 88.0, "slowStreamCount": 3,
                "slowestLane": {"model": "glm-4.6", "provider": "novita", "tps": 1.2, "durationS": 152},
                "reading": "p95 高但 Slow Stream 少 = 长内容非性能问题"},
    "fixers": {"unescapedFired": 12, "curlyFired": 2, "passthrough": 30},
    "ga4": {"exceptions": {"exception_story_parse": {"incomplete": 7, "empty": 2}},
            "firstCharBuckets": {"2s": 350, "5_10s": 180}, "tokenByTier": {"Pro": 500},
            "creditConsume": 120, "creditUsed": 80},
    "comparisonNote": "与上期持平",
}


def clone():
    return json.loads(json.dumps(VALID))


assert errs(VALID) == [], errs(VALID)
# missing required field
b = clone(); del b["id"]; assert any("id" in x for x in errs(b)), "should report missing id"
# bad enum value
b = clone(); b["trigger"] = "hourly"; assert errs(b), "should reject trigger enum"
# bad const
b = clone(); b["schemaVersion"] = 2; assert errs(b), "should reject schemaVersion const"
# type error: count is a string
b = clone(); b["errorCategories"][0]["count"] = "4"; assert errs(b), "should reject string count"
# bool is not integer (Python: bool subclasses int — validator must guard)
b = clone(); b["errorCategories"][0]["count"] = True; assert errs(b), "should reject bool as integer"
# nested array item missing field
b = clone(); del b["errorCategories"][0]["verdict"]; assert any("verdict" in x for x in errs(b))
# nullable: ga4 = null valid
b = clone(); b["ga4"] = None; assert errs(b) == [], errs(b)
# nullable: latency = null valid (fetch-failed scenario)
b = clone(); b["latency"] = None; assert errs(b) == [], errs(b)
# optional sections fully absent still valid
b = clone()
for k in ("latency", "fixers", "ga4"):
    b.pop(k, None)
assert errs(b) == [], errs(b)
# slowestLane = null (no slow streams) valid
b = clone(); b["latency"]["slowestLane"] = None; assert errs(b) == [], errs(b)

# --- WatchSession schema (deploy-watch) ---
WATCH_SCHEMA = load_schema(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                        "..", "schema", "watch-session.schema.json"))


def werrs(inst):
    e = []
    validate(inst, WATCH_SCHEMA, "$", e)
    return e


WATCH_VALID = {
    "id": "2026-06-13T1148-00427-x7q", "schemaVersion": 1,
    "revision": "inkpal-oct20-00427-x7q",
    "deployedAt": "2026-06-13T01:48:00Z", "startedAt": "2026-06-13T01:49:00Z",
    "status": "watching",
    "deployContext": {"gitHash": "1dcf1fd", "commitTitle": "StreamParser 转义终结符兜底",
                      "summary": "本次只动了 StreamParser 转义处理"},
    "watchFocus": [{"text": "盯 变体 D / curly quote 是否回升", "status": "ok"}],
    "schedule": ["+5m", "+10m", "+30m", "+1h", "+4h"],
    "checkpoints": [{"offset": "+5m", "at": "2026-06-13T01:54:00Z",
                     "window": {"startUTC": "2026-06-13T01:48:00Z", "endUTC": "2026-06-13T01:54:00Z"},
                     "categories": [{"name": "变体 D（转义终结符）", "count": 1}],
                     "focusHit": False, "newSignature": False, "verdict": "ok", "note": "无新错误"}],
    "finalVerdict": {"overallStatus": "ok", "text": "观察 4h · 5 检查点。结论：部署稳定。"},
}


def wclone():
    return json.loads(json.dumps(WATCH_VALID))


assert werrs(WATCH_VALID) == [], werrs(WATCH_VALID)
# finalVerdict absent (mid-watch, before final checkpoint) still valid
b = wclone(); del b["finalVerdict"]; assert werrs(b) == [], werrs(b)
# window omitted on a checkpoint still valid (optional)
b = wclone(); del b["checkpoints"][0]["window"]; assert werrs(b) == [], werrs(b)
# empty checkpoints array valid (skeleton just created)
b = wclone(); b["checkpoints"] = []; assert werrs(b) == [], werrs(b)
# bad status enum rejected
b = wclone(); b["status"] = "running"; assert werrs(b), "should reject status enum"
# bad checkpoint verdict enum rejected
b = wclone(); b["checkpoints"][0]["verdict"] = "fine"; assert werrs(b), "should reject verdict enum"
# focusHit must be boolean, not string
b = wclone(); b["checkpoints"][0]["focusHit"] = "false"; assert werrs(b), "should reject string focusHit"
# missing required deployContext rejected
b = wclone(); del b["deployContext"]; assert any("deployContext" in x for x in werrs(b))
# finalVerdict present but missing inner field rejected (null/absent stays valid, tested above)
b = wclone(); del b["finalVerdict"]["overallStatus"]; assert any("overallStatus" in x for x in werrs(b))
b = wclone(); b["finalVerdict"] = None; assert werrs(b) == [], werrs(b)

print("all validator tests passed")
