"""SelectHeatmap の応答（標準入力）から、値の大きい順にスパンを 10 件表示する。"""
import datetime
import json
import sys

raw = sys.stdin.read()
try:
    data = json.loads(raw)
except json.JSONDecodeError:
    sys.exit(f"応答を読めませんでした: {raw[:500]}")
if not isinstance(data, dict) or (data and "series" not in data):
    sys.exit(f"想定外の応答です: {raw[:500]}")

slots = [slot for series in data.get("series", []) for slot in series.get("slots", [])]
if not slots:
    sys.exit("トレースに紐付いたプロファイルがありません。Java アプリの起動から 3 分ほど待って、もう一度試してください。")

is_bytes = ":bytes:" in sys.argv[1]
scale, unit = (1 / 1024**2, "MiB") if is_bytes else (1e-6, "ms")
print("紐付いたスパン数:", sum(int(c) for slot in slots for c in slot.get("counts", [])))

# 同じスパンが複数の区間に出ることがあるので、値の大きいほうだけ残す
best = {}
for slot in slots:
    for e in slot.get("exemplars", []):
        key = (e["traceId"], e["spanId"])
        if key not in best or int(e["value"]) > int(best[key]["value"]):
            best[key] = e
print(f"{'時刻 (UTC)':<19} {unit:>10}  {'traceId':<32}  spanId")
for e in sorted(best.values(), key=lambda e: int(e["value"]), reverse=True)[:10]:
    t = datetime.datetime.fromtimestamp(int(e["timestamp"]) / 1000, datetime.timezone.utc)
    print(f"{t:%Y-%m-%d %H:%M:%S} {int(e['value']) * scale:>10.1f}  {e['traceId']}  {e['spanId']}")
