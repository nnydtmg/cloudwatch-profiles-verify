# deploy.sh / mode.sh / status.sh / destroy.sh が読み込む共通設定
STACK=${STACK:-cw-profiles-verify}
REGION=${REGION:-us-east-1}

instance_id() {
  aws cloudformation describe-stacks --stack-name "$STACK" --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text
}

# インスタンス上でコマンドを 1 つ実行して出力を表示する（SSM Run Command。SSH も Session Manager plugin も不要）
run_remote() {
  local id cmd_id
  id=$(instance_id)
  cmd_id=$(aws ssm send-command --region "$REGION" --instance-ids "$id" \
    --document-name AWS-RunShellScript --parameters "commands=[\"$1\"]" \
    --query Command.CommandId --output text)
  aws ssm wait command-executed --region "$REGION" --command-id "$cmd_id" --instance-id "$id" || true
  aws ssm get-command-invocation --region "$REGION" --command-id "$cmd_id" --instance-id "$id" \
    --query StandardOutputContent --output text
}
