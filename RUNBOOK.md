# CloudWatch Profiles 検証手順

使い方の基本は README.md。ここは差分ビューなどを試すための検証シナリオです。

## 0. 公式ドキュメントで確認できたこと（2026-12-11）

- プロファイラの選択肢は 4 つ：async-profiler（Java）、**OpenTelemetry eBPF profiler（Java 以外はこれ）**、
  ADOT Java エージェント 2.32.0 以降（async-profiler 内蔵）、OTLP を自作して送る方法
- ADOT で profiler を内蔵しているのは **Java だけ**。Python・Node.js などは eBPF profiler を自分で動かす
  （「Profile your application」ページ）
- eBPF profiler は署名しないので、CloudWatch エージェント（または Collector）経由で送る。
  1 プロファイル 16,000 サンプルを超えると拒否されるので `reporter_interval` は上げない。
  `service.name` のないプロセスは `unknown_service` に入る
- eBPF profiler（OSS）の README によれば、HotSpot JVM・Python・Ruby・PHP・Node.js（V8）・Perl・Erlang・.NET と
  ネイティブコードに対応。カーネル 5.10 以降（AL2023 は対象内）。root 権限が必要
- 製品ページの「CloudWatch エージェントの設定 1 つで eBPF を有効化」は、ドキュメントに設定キーが見当たらず未確認。
  このキットはドキュメントどおり eBPF profiler を別プロセス（otelcol-ebpf-profiler）で動かしています

## 1. 作者の環境で確認できたこと（2026-12-11、us-east-1、t4g.medium）

- eBPF profiler に `resource` processor で `service.name` を付ける設定は通り、Python / Node.js は
  `profiles-demo-python` / `profiles-demo-node` として表示された
  （通らない環境では、セットアップが自動で processor なしの設定に切り替え、`unknown_service` に入ります）
- Java の eBPF のデータは `profiles-demo-java-ebpf` にはならず、ADOT と同じ `profiles-demo-java` に
  `cpu` のプロファイルタイプとして入った。中身はほぼ libjvm のフレーム
- Node.js の on-CPU は大半が libnode のアドレス表示で、JS の関数名は一部だけ
- arm64（t4g）で eBPF profiler は問題なく動いた

## 2. 検証シナリオ

### シナリオ A：平常時のフレームグラフ（3 ランタイム）
- 作成から 15 分ほど流してから、各サービスのフレームグラフと Top Functions を見る
- Java（ADOT）：wall と memory（alloc_objects / alloc_space）。`generateOrders`、`sumOrdersFast` など
- Python / Node.js（eBPF）：on-CPU。`build_report` / `buildReport` 配下に `generate_orders` / `generateOrders`

### シナリオ B：wall-clock の「待ち」を thread.state で絞る（Java）
- フィルタなしの wall → アイドルスレッドと `/api/wait` の sleep（SLEEPING）が大半
- `thread.state = RUNNABLE` で絞った画面と比べる
- 同じ Java を eBPF の `cpu`（on-CPU のみ）で見ると、待ちがそもそも出ない。
  「wall-clock と on-CPU の違い」が分かる

### シナリオ C：問題期間を作って差分ビューで比べる
```bash
./mode.sh all slow    # 時刻が出るのでメモ
# 15〜20 分待つ
./mode.sh all fast
```
- 差分ビューで slow の時間帯と fast の時間帯を比べる
- 期待：Java は `sumOrdersSlow`・`buildCsvSlow`、Python は `unique_customers_slow`、Node.js は `uniqueCustomersSlow`
- ローカルでの目安：Java は約 5〜10 倍、Python は約 5 倍、Node.js は約 20 倍遅くなります
- 1 ランタイムずつ切り替えれば、他のサービスに差が出ないことも見せられます

### シナリオ D（任意）：オーバーヘッド
- 公式は「約 2% の CPU オーバーヘッド」。厳密な計測でない旨を明記して、プロファイラを止めた時の CPUUtilization と比べる
  （Java は `OTEL_AWS_PROFILER_ENABLED=false`、eBPF は `systemctl stop otelcol-ebpf-profiler`）

### シナリオ E：トレースからプロファイルにたどる（Java のみ）

確認日：2026-12-12（us-east-1 と us-west-2、t4g.medium、ADOT 2.32.0）

**紐付けに CloudWatch Omni は必須ではない。** Omni のスペースがなく Transaction Search も無効な us-west-2 でも、
クエリ API とコンソールの両方で 1 つのトレースに絞り込めた。Omni が要るのは、トレースの画面から直接プロファイルへ移る操作。

```bash
./trace.sh on          # Java アプリを再起動し、スパンも送る
./mode.sh java slow
# 5 分ほど待つ
./spans.sh alloc       # 紐付いたスパンとトレース ID
./mode.sh java fast
./trace.sh off
```
- トレース ID とスパン ID をサンプルに付けるのは **ADOT Java エージェントだけ**。eBPF profiler と async-profiler 単体は付けないので、
  Python・Node.js は 1 つのトレースに絞ったプロファイルを見られない
- `trace.sh off`（`OTEL_TRACES_EXPORTER=none`）でも、スパンの作成とサンプルへの ID の記録は続く。止まるのはスパンの送信だけ。
  そのため off でも `spans.sh` に ID は出るが、対応するトレースは CloudWatch にない
- CloudWatch コンソール（Omni 不要）：プロファイル画面の Label に `__trace_id__`、値にトレース ID を入力して実行する。
  入力候補に出ず、公式ドキュメントでも見つからないラベルなので、変わる可能性がある。
  リクエストの種類で絞るなら「その他のサンプルラベル」の `operation`（`GET /api/report` など）
- CloudWatch Omni：トレースを開き、**Analyze** → **Analyze profiles**。紐付いていればそのトレースのサンプルだけの
  フレームグラフが開き、紐付いていなければ Omni エージェントがその時間帯のプロファイルを分析する
- Omni で 1 トレースの画面を開くには `./trace.sh on cpu` にする。既定の `wall` では、`wall` とメモリにリンクがあっても
  エージェントの分析になった。Omni は `process_cpu` のリンクを見ていると推測している（既定の構成の `process_cpu` は
  eBPF 由来で ID を持たない）。`cpu` の間は `wall` が取れない
- Omni の設定はアカウントに残る（ドメイン、スペース、IAM ロール、AWS Config のサービスリンクレコーダー、Transaction Search など）。
  `./destroy.sh` では消えない。内容は README の「アカウントで 1 度だけの設定」を参照
- `spans.sh` は `SelectHeatmap` API を使う（コンソールにヒートマップはない）。実行するユーザーに `cloudwatch:GetProfileRecords` が必要
- `wall` では sleep する `/api/wait` のスパンも上位に来る。`/api/report` を探すなら `alloc`
  （slow では、1 リクエストあたり 80 MB 前後を割り当てる `/api/report` が `alloc` の上位に並んだ）
- スパンはスタックのロググループ（既定 `/cw-profiles-verify/spans`、保持 7 日）に入る。アカウント全体の設定である
  Transaction Search は有効にしない。ロググループは Logs Insights で検索できる：
  `fields @timestamp, name, traceId, durationNano | sort durationNano desc | limit 20`
- 以前の版で作ったスタックにはロググループと設定ファイルがないので、`./destroy.sh` してから作り直す

### シナリオ F（任意）
- **Claude Code から読む**：FAQ に「Claude Code などが CloudWatch MCP server 経由でプロファイルを読める」とあります。
  slow 期間の原因関数を Claude Code に探させることもできそうです（未検証）

## 3. 見ておきたい画面

- [ ] Profiles のサービス一覧（java / python / node / unknown_service が並ぶ画面）
- [ ] Java の wall（フィルタなし）と thread.state = RUNNABLE
- [ ] Java の memory の Top Functions
- [ ] Python と Node.js の on-CPU フレームグラフ
- [ ] 差分ビュー（3 ランタイムそれぞれ）
- [ ] トレースから開いたフレームグラフ（Java、シナリオ E）
- [ ] （任意）東京リージョンのコンソール表示

## 4. うまく動かないとき

- `./status.sh` で各サービスの状態、応答時間、ADOT の `Started async-profiler`、eBPF のログを確認
- セットアップのログは インスタンスの `/var/log/profiles-setup.log`（Session Manager で接続して確認）
- セットアップが失敗するとスタック作成も失敗し、自動で削除（ロールバック）されます。
  原因を調べたいときは deploy.sh の `aws cloudformation deploy` に `--disable-rollback` を付けて作り直す
- `./spans.sh` が空のとき：Java アプリの起動から 3 分ほど待つ
- トレースが見つからないとき：`./status.sh` の Java span export が on か、ロググループにスパンが届いているかを確認。
  スパンがなければ インスタンスの `journalctl -u profiles-java` でエクスポートのエラーを見る
- プロファイルは最初の 60 秒の区切りのあとに届くので、作成後 2〜3 分は待つ

## 参考（公式）

- Profiles in Amazon CloudWatch: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Profiles.html
- Profile your application: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Profiles-publish-generate.html
- Send profiles to CloudWatch: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Profiles-publish-emit.html
- Profile a Java application on Amazon EC2: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Profiles-getting-started-ec2.html
- Go from a trace to a profile: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-profiles-traces.html
- Find costly spans with a heatmap: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Profiles-query-heatmap.html
- Sending spans to your own log group: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Transaction-Search-custom-log-group.html
- OpenTelemetry eBPF profiler: https://github.com/open-telemetry/opentelemetry-ebpf-profiler
