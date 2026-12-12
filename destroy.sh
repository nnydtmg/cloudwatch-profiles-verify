#!/bin/bash
# 検証環境をすべて削除する
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
echo "スタック $STACK（$REGION）を削除します。"
aws cloudformation delete-stack --stack-name "$STACK" --region "$REGION"
aws cloudformation wait stack-delete-complete --stack-name "$STACK" --region "$REGION"
echo "削除しました。"
