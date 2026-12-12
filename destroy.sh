#!/bin/bash
# 検証環境をすべて削除する。使い方: ./destroy.sh [--logs]
#   --logs … Omni や Transaction Search が作った、アカウント共有のロググループも確認のうえ削除する
#            （ほかのアプリのデータも入るので、既定では消さない）
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
case "${1:-}" in ""|--logs) ;; *) echo "usage: ./destroy.sh [--logs]"; exit 2 ;; esac

# 指定した名前と完全に一致するロググループがあれば、その名前を返す
find_log_group() {
  aws logs describe-log-groups --region "$REGION" --log-group-name-prefix "$1" \
    --query "logGroups[?logGroupName=='$1'].logGroupName" --output text
}

echo "スタック $STACK（$REGION）を削除します。"
aws cloudformation delete-stack --stack-name "$STACK" --region "$REGION"
aws cloudformation wait stack-delete-complete --stack-name "$STACK" --region "$REGION"
# 遅れて届いた書き込みで、スタックの削除直後に同じ名前のロググループが作り直されることがある（保持期間なしで残る）
sleep 20
SPANS_LOG_GROUP="/$STACK/spans"
if [ -n "$(find_log_group "$SPANS_LOG_GROUP")" ]; then
  aws logs delete-log-group --region "$REGION" --log-group-name "$SPANS_LOG_GROUP"
  echo "作り直されていたロググループ $SPANS_LOG_GROUP も削除しました。"
fi
echo "スタックを削除しました。"

if [ "${1:-}" = --logs ]; then
  for name in aws/spans /aws/application-signals/data; do
    [ -n "$(find_log_group "$name")" ] || { echo "$name：ありません"; continue; }
    echo
    echo "$name（$REGION）はアカウント全体で共有するロググループです。ほかのアプリのスパンや指標も消え、元に戻せません。"
    answer=
    read -r -p "削除するなら yes と入力: " answer || true
    if [ "$answer" = yes ]; then
      aws logs delete-log-group --region "$REGION" --log-group-name "$name"
      echo "$name を削除しました。"
    else
      echo "$name は残しました。"
    fi
  done
fi
