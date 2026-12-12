#!/bin/bash
# 3 つのアプリに負荷をかけ続ける
while true; do
  for port in 8080 8081 8082; do
    curl -s -o /dev/null "http://127.0.0.1:$port/api/report"
    curl -s -o /dev/null "http://127.0.0.1:$port/api/wait"
  done
  sleep 0.2
done
