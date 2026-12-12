import sys, pathlib
root = pathlib.Path(sys.argv[1])

FILES = [
    ("/opt/profiles-demo/java/ProfilesDemo.java", "app/ProfilesDemo.java", "000644"),
    ("/opt/profiles-demo/python/app.py", "app/app.py", "000644"),
    ("/opt/profiles-demo/node/app.js", "app/app.js", "000644"),
    ("/etc/otelcol-ebpf-profiler/config.yaml", "instance/ebpf-config.yaml", "000644"),
    ("/etc/otelcol-ebpf-profiler/config-plain.yaml", "instance/ebpf-config-plain.yaml", "000644"),
    ("/etc/systemd/system/profiles-java.service", "instance/profiles-java.service", "000644"),
    ("/etc/systemd/system/profiles-python.service", "instance/profiles-python.service", "000644"),
    ("/etc/systemd/system/profiles-node.service", "instance/profiles-node.service", "000644"),
    ("/etc/systemd/system/otelcol-ebpf-profiler.service", "instance/otelcol-ebpf-profiler.service", "000644"),
    ("/etc/systemd/system/profiles-load.service", "instance/profiles-load.service", "000644"),
    ("/usr/local/bin/profiles-load.sh", "instance/profiles-load.sh", "000755"),
    ("/usr/local/bin/profiles-mode", "instance/profiles-mode", "000755"),
    ("/usr/local/bin/profiles-trace", "instance/profiles-trace", "000755"),
    ("/usr/local/bin/profiles-status", "instance/profiles-status", "000755"),
    ("/usr/local/bin/profiles-setup.sh", "instance/profiles-setup.sh", "000755"),
]

def indent(s, n):
    pad = " " * n
    return "\n".join(pad + l if l.strip() else "" for l in s.split("\n"))

blocks = []
for dest, src, mode in FILES:
    text = (root / src).read_text().rstrip("\n")
    assert "\t" not in text, src
    blocks.append(
        f"              {dest}:\n"
        f"                mode: \"{mode}\"\n"
        f"                owner: root\n"
        f"                group: root\n"
        f"                content: |\n" + indent(text, 18)
    )
files_yaml = "\n".join(blocks)

template = r'''AWSTemplateFormatVersion: "2010-09-09"
Description: >-
  CloudWatch Profiles (public preview) verification environment for the AWS Community Builders
  advent calendar article. One EC2 instance (Amazon Linux 2023) with the CloudWatch agent,
  a Java app profiled by the ADOT Java agent, and Python / Node.js apps profiled by the
  OpenTelemetry eBPF profiler, all under constant load. No inbound access. Delete the stack
  when you finish.

Parameters:
  InstanceType:
    Type: String
    Default: t4g.medium
    AllowedValues: [t4g.medium, t4g.large, t3.medium, t3.large]
    Description: t4g は arm64、t3 は x86_64。AMI は自動で合わせます。

Mappings:
  AmiByInstanceType:
    t4g.medium: { Name: /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 }
    t4g.large:  { Name: /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 }
    t3.medium:  { Name: /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 }
    t3.large:   { Name: /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 }

Resources:
  Vpc:
    Type: AWS::EC2::VPC
    Properties:
      CidrBlock: 10.80.0.0/16
      EnableDnsSupport: true
      EnableDnsHostnames: true
      Tags: [{ Key: Name, Value: cw-profiles-verify }]

  InternetGateway:
    Type: AWS::EC2::InternetGateway
    Properties:
      Tags: [{ Key: Name, Value: cw-profiles-verify }]

  GatewayAttachment:
    Type: AWS::EC2::VPCGatewayAttachment
    Properties:
      VpcId: !Ref Vpc
      InternetGatewayId: !Ref InternetGateway

  PublicSubnet:
    Type: AWS::EC2::Subnet
    Properties:
      VpcId: !Ref Vpc
      CidrBlock: 10.80.0.0/24
      AvailabilityZone: !Select [0, !GetAZs ""]
      MapPublicIpOnLaunch: true
      Tags: [{ Key: Name, Value: cw-profiles-verify-public }]

  RouteTable:
    Type: AWS::EC2::RouteTable
    Properties:
      VpcId: !Ref Vpc
      Tags: [{ Key: Name, Value: cw-profiles-verify }]

  DefaultRoute:
    Type: AWS::EC2::Route
    DependsOn: GatewayAttachment
    Properties:
      RouteTableId: !Ref RouteTable
      DestinationCidrBlock: 0.0.0.0/0
      GatewayId: !Ref InternetGateway

  SubnetRouteTableAssociation:
    Type: AWS::EC2::SubnetRouteTableAssociation
    Properties:
      SubnetId: !Ref PublicSubnet
      RouteTableId: !Ref RouteTable

  InstanceSecurityGroup:
    Type: AWS::EC2::SecurityGroup
    Properties:
      GroupDescription: No inbound. Outbound only (packages, CloudWatch, SSM).
      VpcId: !Ref Vpc
      SecurityGroupEgress:
        - IpProtocol: "-1"
          CidrIp: 0.0.0.0/0
      Tags: [{ Key: Name, Value: cw-profiles-verify }]

  InstanceRole:
    Type: AWS::IAM::Role
    Properties:
      AssumeRolePolicyDocument:
        Version: "2012-10-17"
        Statement:
          - Effect: Allow
            Principal: { Service: ec2.amazonaws.com }
            Action: sts:AssumeRole
      ManagedPolicyArns:
        # cloudwatch:PutProfileRecords を含む
        - arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy
        # Session Manager と Run Command（mode.sh / status.sh）用
        - arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
      Policies:
        - PolicyName: cfn-init-and-signal
          PolicyDocument:
            Version: "2012-10-17"
            Statement:
              - Effect: Allow
                Action:
                  - cloudformation:DescribeStackResource
                  - cloudformation:SignalResource
                Resource: !Ref AWS::StackId

  InstanceProfile:
    Type: AWS::IAM::InstanceProfile
    Properties:
      Roles: [!Ref InstanceRole]

  # ./trace.sh on のときに Java アプリのスパンを入れる（スタックと一緒に消える）
  SpansLogGroup:
    Type: AWS::Logs::LogGroup
    Properties:
      LogGroupName: !Sub "/${AWS::StackName}/spans"
      RetentionInDays: 7

  Instance:
    Type: AWS::EC2::Instance
    DependsOn: DefaultRoute
    CreationPolicy:
      # セットアップが終わってからスタック作成を完了にする
      ResourceSignal:
        Count: 1
        Timeout: PT30M
    Metadata:
      AWS::CloudFormation::Init:
        config:
          files:
__FILES__
    Properties:
      InstanceType: !Ref InstanceType
      ImageId: !Sub
        - "{{resolve:ssm:${AmiName}}}"
        - AmiName: !FindInMap [AmiByInstanceType, !Ref InstanceType, Name]
      IamInstanceProfile: !Ref InstanceProfile
      SubnetId: !Ref PublicSubnet
      SecurityGroupIds: [!Ref InstanceSecurityGroup]
      # 負荷が続いても CPU クレジットの追加料金が出ないよう standard にする
      CreditSpecification:
        CPUCredits: standard
      MetadataOptions:
        HttpTokens: required
      BlockDeviceMappings:
        - DeviceName: /dev/xvda
          Ebs: { VolumeSize: 20, VolumeType: gp3, Encrypted: true, DeleteOnTermination: true }
      Tags:
        - { Key: Name, Value: cw-profiles-verify }
        - { Key: Project, Value: cw-profiles-verify }
      UserData:
        Fn::Base64: !Sub |
          #!/bin/bash
          set -uxo pipefail
          exec > >(tee -a /var/log/profiles-setup.log) 2>&1
          rc=0
          printf 'REGION=%s\nSPANS_LOG_GROUP=%s\n' "${AWS::Region}" "${SpansLogGroup}" > /etc/profiles-demo.env
          dnf install -y aws-cfn-bootstrap || rc=1
          if [ "$rc" -eq 0 ]; then
            /opt/aws/bin/cfn-init -v --stack ${AWS::StackName} --resource Instance --region ${AWS::Region} || rc=1
          fi
          if [ "$rc" -eq 0 ]; then
            /usr/local/bin/profiles-setup.sh || rc=1
          fi
          /opt/aws/bin/cfn-signal -e "$rc" --stack ${AWS::StackName} --resource Instance --region ${AWS::Region}

Outputs:
  InstanceId:
    Value: !Ref Instance
  ConnectCommand:
    Description: SSM Session Manager で接続（Session Manager plugin が必要。CloudShell なら不要）
    Value: !Sub "aws ssm start-session --target ${Instance} --region ${AWS::Region}"
  SpansLogGroupName:
    Value: !Ref SpansLogGroup
  ProfilesConsole:
    Value: !Sub "https://${AWS::Region}.console.aws.amazon.com/cloudwatch/home?region=${AWS::Region}"
'''.replace("__FILES__", files_yaml)

(root / "template.yaml").write_text(template)
print("template bytes:", len(template.encode()))
