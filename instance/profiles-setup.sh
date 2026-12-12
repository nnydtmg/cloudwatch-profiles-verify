#!/bin/bash
# CloudWatch Profiles 検証環境のセットアップ（Amazon Linux 2023、cfn-init が置いたファイルを使う）
set -euxo pipefail

TOKEN=$(curl -sX PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
REGION=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/placement/region)
ARCH=$(uname -m); [ "$ARCH" = "aarch64" ] && PKGARCH=arm64 || PKGARCH=amd64

# 1. パッケージ（Java 21、Python 3、Node.js、CloudWatch エージェント）
dnf install -y amazon-cloudwatch-agent java-21-amazon-corretto-devel python3
dnf install -y nodejs22 || dnf install -y nodejs20 || dnf install -y nodejs
NODE_BIN=$(ls /usr/bin/node-2[0-9] 2>/dev/null | sort -V | tail -n 1 || true)
[ -n "$NODE_BIN" ] || NODE_BIN=$(command -v node)
ln -sf "$NODE_BIN" /usr/local/bin/profiles-node

# 2. CloudWatch エージェント（profiles には 1.300075.0 以降。OTLP は 127.0.0.1 だけで受ける）
cat > /opt/aws/amazon-cloudwatch-agent/etc/profiles-verify.json <<JSON
{
  "agent": { "region": "$REGION" },
  "opentelemetry": { "collect": { "otlp": { "http_endpoint": "127.0.0.1:4318" } } }
}
JSON
CTL=/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl
$CTL -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/profiles-verify.json
sleep 5
if ! grep -q 'profiles/otlp' /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.yaml; then
  echo "dnf の CloudWatch エージェントは profiles 非対応のため、S3 の最新版に入れ替えます"
  curl -sSfLo /tmp/amazon-cloudwatch-agent.rpm "https://amazoncloudwatch-agent.s3.amazonaws.com/amazon_linux/$PKGARCH/latest/amazon-cloudwatch-agent.rpm"
  rpm -U /tmp/amazon-cloudwatch-agent.rpm
  $CTL -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/profiles-verify.json
  sleep 5
fi
grep -q 'profiles/otlp' /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.yaml

# 3. ADOT Java エージェント（2.32.0 以降が async-profiler を内蔵）
ADOT_VERSION=v2.32.0
mkdir -p /opt/aws-opentelemetry-agent
cd /opt/aws-opentelemetry-agent
curl -sSfLo aws-opentelemetry-agent.jar "https://github.com/aws-observability/aws-otel-java-instrumentation/releases/download/$ADOT_VERSION/aws-opentelemetry-agent.jar"
curl -sSfL "https://github.com/aws-observability/aws-otel-java-instrumentation/releases/download/$ADOT_VERSION/aws-opentelemetry-agent.jar.sha256" | sha256sum -c -

# 4. OpenTelemetry eBPF profiler（Python・Node.js など Java 以外はこれで取る）
EBPF_VERSION=0.167.0
case "$PKGARCH" in
  arm64) EBPF_SHA256=1a913539e49955df8203c582a920bd0bf93f7073810d05b52406f89f2d490e98 ;;
  amd64) EBPF_SHA256=ad2438b131be927080bb9674f32580af43224bbdb440ef24c840912427a2fe53 ;;
esac
mkdir -p /opt/otelcol-ebpf-profiler
curl -sSfLo /tmp/otelcol-ebpf-profiler.tar.gz "https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v$EBPF_VERSION/otelcol-ebpf-profiler_${EBPF_VERSION}_linux_$PKGARCH.tar.gz"
echo "$EBPF_SHA256  /tmp/otelcol-ebpf-profiler.tar.gz" | sha256sum -c -
tar xzf /tmp/otelcol-ebpf-profiler.tar.gz -C /opt/otelcol-ebpf-profiler otelcol-ebpf-profiler
EBPF=/opt/otelcol-ebpf-profiler/otelcol-ebpf-profiler
# service.name を付ける processor が profiles に未対応なら、付けない設定に切り替える
if ! $EBPF validate --config /etc/otelcol-ebpf-profiler/config.yaml --feature-gates=+service.profilesSupport; then
  echo "resource processor が使えないため、service.name なしの設定に切り替えます（unknown_service に入ります）"
  cp /etc/otelcol-ebpf-profiler/config-plain.yaml /etc/otelcol-ebpf-profiler/config.yaml
fi

# 5. サンプルアプリ（Java はコンパイルしておき、起動時のコンパイルのフレームを出さない）
useradd --system --home /opt/profiles-demo --shell /sbin/nologin profiles || true
mkdir -p /opt/profiles-demo/java/classes /opt/profiles-demo/java/profiler-data
javac -d /opt/profiles-demo/java/classes /opt/profiles-demo/java/ProfilesDemo.java
for rt in java python node; do echo fast > /opt/profiles-demo/$rt/mode; done
chown -R profiles:profiles /opt/profiles-demo
chmod 644 /opt/profiles-demo/*/mode

# 6. 起動
systemctl daemon-reload
systemctl enable --now profiles-java.service profiles-python.service profiles-node.service
systemctl enable --now otelcol-ebpf-profiler.service || echo "WARN: eBPF profiler did not start"
systemctl enable --now profiles-load.service

# 7. 3 つのアプリが応答するまで待つ（応答しなければスタック作成を失敗させる）
for port in 8080 8081 8082; do
  for i in $(seq 1 60); do
    curl -sf "http://127.0.0.1:$port/health" >/dev/null && break
    [ "$i" -eq 60 ] && { echo "app on port $port did not start"; exit 1; }
    sleep 2
  done
done
/usr/local/bin/profiles-status || true
echo "SETUP COMPLETE"
