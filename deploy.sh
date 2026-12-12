#!/bin/bash
# 検証環境を作る。使い方: ./deploy.sh [インスタンスタイプ]（既定 t4g.medium）
# リージョンとスタック名は環境変数 REGION / STACK で変えられる（既定 us-east-1 / cw-profiles-verify）
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
TYPE=${1:-t4g.medium}
echo "スタック $STACK を $REGION に作成します（$TYPE）。セットアップ完了まで 10〜15 分ほど待ちます。"
aws cloudformation deploy --stack-name "$STACK" --region "$REGION" \
  --template-file template.yaml --capabilities CAPABILITY_IAM \
  --parameter-overrides InstanceType="$TYPE"
aws cloudformation describe-stacks --stack-name "$STACK" --region "$REGION" \
  --query "Stacks[0].Outputs" --output table
echo "完了。数分後から CloudWatch コンソールの Profiles にデータが出ます。状態確認は ./status.sh"
echo "終わったら ./destroy.sh で削除してください（削除するまで EC2 などの料金がかかります）"
