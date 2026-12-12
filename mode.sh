#!/bin/bash
# 遅い実装と速い実装を切り替える。使い方: ./mode.sh <java|python|node|all> <slow|fast>
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
case "${1:-}" in java|python|node|all) ;; *) echo "usage: ./mode.sh <java|python|node|all> <slow|fast>"; exit 2 ;; esac
case "${2:-}" in slow|fast) ;; *) echo "usage: ./mode.sh <java|python|node|all> <slow|fast>"; exit 2 ;; esac
run_remote "/usr/local/bin/profiles-mode $1 $2"
