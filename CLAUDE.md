# CloudWatch Profiles 検証環境

CloudWatch Profiles（パブリックプレビュー）を EC2 1 台で検証する環境です。
使い方は README.md、検証シナリオは RUNBOOK.md。

## ルール
- デプロイ・削除・モード切り替えなど AWS に変更を加えるコマンド（deploy.sh / destroy.sh / mode.sh / trace.sh を含む）は、実行前に必ずユーザーに確認する
- 使い終わったらスタックの削除を提案する（EC2 とパブリック IPv4 の料金がかかるため）
- 認証情報（アクセスキー、アカウント ID など）をファイルに書かない・コミットしない
- `app/` と `instance/` を変えたら `python3 tools/build_template.py .` で `template.yaml` を作り直し、`cfn-lint template.yaml` を通す
- 既定リージョンは us-east-1
