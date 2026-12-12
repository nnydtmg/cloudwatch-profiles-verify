# CloudWatch Profiles を EC2 1 台で試すキット（Java / Python / Node.js）

Amazon CloudWatch Profiles（パブリックプレビュー）を、コマンド 1 つで作って 1 つで消せる検証環境です。
同じ「遅い処理」を Java・Python・Node.js の 3 つで動かし、プロファイラの取り方の違いと差分ビューを試せます。

> [!IMPORTANT]
> CloudWatch Profiles は 2026 年 12 月時点でパブリックプレビューです。仕様・対応リージョン・料金は変わる可能性があります。
> 検証用の環境なので、本番ではなく検証用の AWS アカウントで使ってください。

| ランタイム | プロファイラ | 取れるもの | サービス名 |
|---|---|---|---|
| Java 21 | ADOT Java エージェント 2.32.0（async-profiler 内蔵） | wall-clock（on/off CPU）、メモリ割り当て | `profiles-demo-java` |
| Python 3 | OpenTelemetry eBPF profiler 0.167.0 | on-CPU | `profiles-demo-python` |
| Node.js | OpenTelemetry eBPF profiler 0.167.0 | on-CPU | `profiles-demo-node` |

eBPF profiler はホストの全プロセスを見るので、Java プロセスの on-CPU も取れます。
作者の環境（2026-12-11、us-east-1）では、Java の eBPF のデータは別名にならず `profiles-demo-java` に入り、
`cpu` のプロファイルタイプとして ADOT の wall・メモリと並びました。
名前を付けていないプロセス（CloudWatch エージェントなど）は `unknown_service` に入ります。

## 構成

```
AWS アカウント（既定 us-east-1）
└─ VPC 10.80.0.0/16 ─ パブリックサブネット（インバウンドなし、アウトバウンドのみ）
   └─ EC2 1 台（Amazon Linux 2023、既定 t4g.medium、IMDSv2 必須、EBS 暗号化）
      ├─ Java アプリ ＋ ADOT Java エージェント ─┐
      ├─ Python アプリ                         │
      ├─ Node.js アプリ                        │ OTLP/HTTP（127.0.0.1:4318）
      ├─ eBPF profiler（全プロセスを観測）  ─────┤
      ├─ 負荷スクリプト（3 つのアプリを常に叩く）  │
      └─ CloudWatch エージェント ◀─────────────┘
            └─ インスタンスロールで署名して送信 ──▶ CloudWatch Profiles
```

## 前提

- AWS CLI v2 と bash（**AWS CloudShell ならそのまま動きます**）
- EC2・VPC・IAM ロール・CloudFormation スタックを作れる権限（スタックが IAM ロールを作るので `CAPABILITY_IAM` を付けてデプロイします）
- コンソールでプロファイルを見るユーザーに `cloudwatch:GetProfileRecords`

## 使い方

```bash
git clone https://github.com/nnydtmg/cloudwatch-profiles-verify.git
cd cloudwatch-profiles-verify

./deploy.sh                 # 作成（既定 us-east-1、t4g.medium。完了まで 10〜15 分）
./status.sh                 # 状態確認（各サービス、応答時間、プロファイラの起動）
./mode.sh all slow          # 遅い実装に切り替え（java / python / node / all）
./mode.sh all fast          # 元に戻す
./trace.sh on               # Java のスパンも送り、プロファイルに紐付いたトレースを開けるようにする（off で戻す）
./spans.sh alloc            # 紐付いたスパンを値の大きい順に表示（wall / alloc、直近の分数も指定可）
./destroy.sh                # 削除
./destroy.sh --logs         # 削除に加えて、アカウント共有のロググループも確認のうえ削除（下の「アカウントで 1 度だけの設定」を参照）
```

- `REGION=<YOUR_REGION> ./deploy.sh` のようにリージョンを変えられます（他のスクリプトにも同じ `REGION` を付けてください）
- `STACK=<YOUR_STACK_NAME>` でスタック名も変えられます（既定 `cw-profiles-verify`）
- `./deploy.sh t3.medium` で x86_64 にもできます（t4g.medium / t4g.large / t3.medium / t3.large）
- SSH も Session Manager plugin も不要です（`status.sh`・`mode.sh`・`trace.sh` は SSM Run Command を使います）

## 費用（us-east-1、2026 年 12 月時点）

- CloudWatch Profiles：プレビュー中は追加料金なし
- EC2 t4g.medium：$0.0336/時、パブリック IPv4：$0.005/時、EBS gp3 20GB：月 $1.6 相当
- 合計でおよそ **1 日 $1**。CPU クレジットは standard にしているので、負荷が続いても追加料金は出ません
- `./trace.sh on` の間は、スパンの取り込みと保存に CloudWatch の料金が別にかかります（既定は off。全リクエストを記録するので、確認が済んだら off に）
- **使い終わったら `./destroy.sh`** で消してください。消すまで料金がかかります

## アカウントで 1 度だけの設定（CloudWatch Omni を使う場合）

このキットは、アカウント全体の設定を変えません。プロファイルを見る、`__trace_id__` で 1 つのトレースに絞る、`./spans.sh` を使う、
のどれにも Omni は不要です。トレースの画面から直接プロファイルを開きたいときだけ、
[Omni の初期設定](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-set-up-omni-for-a-single-account.html)が必要です。
**初期設定は 1 度だけで済み、スタックを作り直しても再設定は要りません。** その代わり `./destroy.sh` では消えません。

2026 年 12 月 12 日に us-east-1 で設定したときに、作られたものと変わったもの：

| 対象 | 内容 | 範囲 |
|---|---|---|
| Omni のドメイン | 1 つ。リージョンは後から変えられない | アカウント |
| Omni のスペース | 1 つ。そのリージョンのデータだけを読む | リージョン |
| IAM ロール | `CloudWatchOmniSpaceAccessRole-*`、`CloudWatchOmniDatasetIntegrationExecutionRole-*` とサービスリンクロール | アカウント |
| Transaction Search | X-Ray のスパンの送り先が CloudWatch Logs に変わる（インデックス率は 1%） | リージョン |
| ログのリソースポリシー | `OmniTransactionSearchXRayAccess` | リージョン |
| AWS Config のサービスリンクレコーダー | `AWSConfigurationRecorderForCloudWatch`（`INTERNAL` なので AWS Config の料金なし） | リージョン |
| そのほか | メトリクスの OTel エンリッチメント（基本）、Dataset への転送、リソースのメタデータ収集 | リージョン |
| ロググループ | `aws/spans`（保持 30 日）と `/aws/application-signals/data`（保持期間なし） | リージョン |

- 初期設定の画面でオフにしたもの：リソースタグのエンリッチメント（有料）、AgentCore の評価用ロール、Experiments 用ロール、
  アラート用の許可、Observations、スペース用ロールの追加権限 3 つ
- 設定したままだと、同じリージョンで動くほかのアプリのスパンも Transaction Search の料金の対象になります
- ロググループは `./destroy.sh --logs` で消せます。1 つずつ確認し、`yes` と入力したものだけ削除します。
  Transaction Search が有効なままなら、次にスパンが届いたときに作り直される可能性があります（未確認）
- Omni をやめるときは、スペース、ドメインの順に削除します（スペースが残っているとドメインは消せません）。
  Transaction Search などの設定は、Omni を消しただけで元に戻るかを確認していません

いまの状態は次のコマンドで確認できます。

```bash
aws xray get-trace-segment-destination --region us-east-1            # CloudWatchLogs なら Transaction Search が有効
aws configservice list-configuration-recorders --region us-east-1
aws iam list-roles --query "Roles[?contains(RoleName,'CloudWatchOmni')].RoleName"
aws logs describe-log-groups --region us-east-1 --query "logGroups[].logGroupName"
```

## セキュリティについて

- **このリポジトリには認証情報を含めていません。** アカウント ID、アクセスキー、パスワードなどを書き込む箇所もありません。
  AWS への認証は、実行する環境の AWS CLI の設定（CloudShell ならログイン中のユーザー）をそのまま使います
- アクセスキーをスクリプトや設定ファイルに書かないでください。`.gitignore` で `.env` や認証情報ファイルを除外しています
- インスタンスはインバウンドを一切開けていません。OTLP の 4318 番も `127.0.0.1` だけで受けます
- IMDSv2 を必須にし、EBS は暗号化しています
- インスタンスロールに付くのは、AWS 管理ポリシーの `CloudWatchAgentServerPolicy`（`cloudwatch:PutProfileRecords` を含む）と
  `AmazonSSMManagedInstanceCore`、それに cfn-init 用にこのスタックだけを対象にした CloudFormation の 2 つの権限です
- eBPF profiler は root で動き、ホスト上の全プロセスのメモリと環境変数を読めます。本番に持ち込むときは、対象のホストと権限を検討してください
- 外部からダウンロードするもの（ADOT Java エージェント、eBPF profiler）はバージョンを固定し、SHA-256 を照合しています

## 何が起きるか

`/api/report` は注文データから重複のない顧客一覧を作ります。`slow` にすると、各言語で
「リストの線形探索で重複を除く（O(n²)）」遅い実装に切り替わります（Java は 1 行ごとの `Pattern.compile` と
String の `+` 連結）。負荷スクリプトが常に 3 つのアプリを叩いているので、`slow` にした時間帯と
`fast` の時間帯を差分ビューで比べると、遅い関数が浮き上がります。切り替えた時刻（UTC）は `./status.sh` に出ます。

作者の環境では、Python の差分ビューで `unique_customers_slow` が Added として表示されました。
検証の流れは [RUNBOOK.md](RUNBOOK.md) にまとめています。

## ファイル

| ファイル | 中身 |
|---|---|
| `template.yaml` | CloudFormation テンプレート（下の `app/` と `instance/` を cfn-init で配置） |
| `app/` | サンプルアプリ（Java / Python / Node.js、外部ライブラリなし） |
| `instance/` | インスタンス側のセットアップ、systemd ユニット、eBPF profiler の設定 |
| `deploy.sh` ほか | 作成・状態確認・切り替え・削除 |
| `trace.sh` / `spans.sh` | トレースとの紐付けの切り替えと確認（RUNBOOK のシナリオ E） |
| `tools/build_template.py` | `app/` と `instance/` から `template.yaml` を作り直すスクリプト |
| `RUNBOOK.md` | 検証シナリオと、うまく動かないときの確認方法 |
| `CLAUDE.md` | Claude Code でこのキットを扱うときの約束ごと |

`app/` や `instance/` を変えたら `python3 tools/build_template.py .` で `template.yaml` を作り直してください。

## 参考

- [Profiles in Amazon CloudWatch](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Profiles.html)
- [Profile your application](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Profiles-publish-generate.html)
- [OpenTelemetry eBPF profiler](https://github.com/open-telemetry/opentelemetry-ebpf-profiler)

## ライセンス

[LICENSE](LICENSE) を参照してください。
