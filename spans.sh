#!/bin/bash
# トレースに紐付いた Java のプロファイルを探し、値の大きいスパンのトレース ID を表示する（SelectHeatmap API）
# 使い方: ./spans.sh [wall|alloc] [直近何分か（既定 30、最大 1440）]
#   wall  … 経過時間。sleep する /api/wait のスパンも上位に来る
#   alloc … メモリ割り当て。/api/report のスパンを探しやすい
# トレースを開けるのは ./trace.sh on の間に記録されたスパンだけ（off の間も ID は付くが、スパンは送られない）
# 実行するユーザーに cloudwatch:GetProfileRecords が必要
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
usage() { echo "usage: ./spans.sh [wall|alloc] [minutes (1-1440)]"; exit 2; }
case "${1:-wall}" in
  wall) TYPE=wall:wall:nanoseconds:wall:nanoseconds ;;
  alloc) TYPE=memory:alloc_space:bytes:alloc_space:bytes ;;
  *) usage ;;
esac
MINUTES=${2:-30}
[[ "$MINUTES" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$MINUTES" -le 1440 ] || usage

NOW=$(date +%s)
BODY=$(printf '{"profileTypeID":"%s","labelSelector":"{service_name=\\"profiles-demo-java\\"}","step":60,"queryType":"HEATMAP_QUERY_TYPE_SPAN","exemplarType":"EXEMPLAR_TYPE_SPAN","start":%d,"end":%d}' \
  "$TYPE" "$(( (NOW - MINUTES * 60) * 1000 ))" "$(( NOW * 1000 ))")

# 認証情報はプロセス一覧に出ないよう、引数ではなく標準入力の設定として curl に渡す
CREDS=$(aws configure export-credentials --format env-no-export)
cred() { sed -n "s/^$1=//p" <<<"$CREDS"; }
TOKEN=$(cred AWS_SESSION_TOKEN)
{
  printf 'user = "%s:%s"\n' "$(cred AWS_ACCESS_KEY_ID)" "$(cred AWS_SECRET_ACCESS_KEY)"
  if [ -n "$TOKEN" ]; then printf 'header = "x-amz-security-token: %s"\n' "$TOKEN"; fi
} | curl -sS --fail-with-body -K - --aws-sigv4 "aws:amz:$REGION:monitoring" \
  -H "Content-Type: application/json" --data "$BODY" \
  "https://monitoring.$REGION.amazonaws.com/querier.v1.QuerierService/SelectHeatmap" \
  | python3 tools/format_spans.py "$TYPE"
