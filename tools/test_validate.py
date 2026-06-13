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

print("all validator tests passed")
