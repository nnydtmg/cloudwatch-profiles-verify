#!/bin/bash
# Java アプリのトレース送信を切り替える（Java アプリは再起動する）。使い方: ./trace.sh <on|off> [wall|cpu]（cpu は Omni で 1 トレースの画面を開くとき用）
set -euo pipefail
cd "$(dirname "$0")"
source ./_common.sh
usage() { echo "usage: ./trace.sh <on|off> [wall|cpu]"; exit 2; }
case "${1:-}" in on|off) ;; *) usage ;; esac
case "${2:-wall}" in wall|cpu) ;; *) usage ;; esac
run_remote "/usr/local/bin/profiles-trace $1 ${2:-wall}"
