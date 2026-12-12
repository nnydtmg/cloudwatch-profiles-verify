#!/bin/bash
# 検証環境の状態（サービス、応答時間、プロファイラの起動、切り替えの履歴）を表示する
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
run_remote "/usr/local/bin/profiles-status"
