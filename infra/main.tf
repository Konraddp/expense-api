# ---------------------------------------------------------------------------
# Netzwerk: das Default-VPC, das jedes AWS-Konto pro Region schon hat.
# Kein eigenes VPC und vor allem kein NAT Gateway: das würde laufend kosten.
# ---------------------------------------------------------------------------
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

# Aktuelles Amazon Linux 2023 für ARM. AWS pflegt die AMI-ID in einem
# öffentlichen SSM-Parameter, so muss keine ID fest im Code stehen.
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

# ---------------------------------------------------------------------------
# Firewall: nur HTTP rein. Kein SSH-Port, Zugriff läuft über SSM.
# ---------------------------------------------------------------------------
resource "aws_security_group" "app" {
  name        = "expense-api"
  description = "HTTP access to expense-api"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  for_each = toset(var.allowed_http_cidrs)

  security_group_id = aws_security_group.app.id
  description       = "HTTP"
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

# Raus darf der Server: Images von ghcr.io/Docker Hub ziehen, SSM erreichen, Updates.
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.app.id
  description       = "All outbound"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------------------------------------------------------------------------
# Rolle des Servers: darf nur mit SSM sprechen (Agent für Run Command).
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name               = "expense-api-instance"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "instance_ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "instance" {
  name = "expense-api-instance"
  role = aws_iam_role.instance.name
}

# ---------------------------------------------------------------------------
# Der Server
# ---------------------------------------------------------------------------
resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.al2023_arm64.insecure_value
  instance_type               = var.instance_type
  subnet_id                   = sort(data.aws_subnets.default.ids)[0]
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = aws_iam_instance_profile.instance.name
  associate_public_ip_address = true

  user_data = templatefile("${path.module}/user-data.sh.tftpl", {
    compose_version = var.compose_version
  })
  user_data_replace_on_change = true

  # IMDSv2 erzwingen: schützt die Zugangsdaten der Instanz-Rolle vor SSRF-Angriffen.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 10
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "expense-api"
  }

  lifecycle {
    # Ein neues AMI würde sonst die Instanz ersetzen (und die Datenbank mitnehmen).
    ignore_changes = [ami]
  }
}

# ---------------------------------------------------------------------------
# GitHub Actions -> AWS per OIDC: keine gespeicherten AWS-Schlüssel in GitHub.
# ---------------------------------------------------------------------------
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Nur Jobs aus genau diesem Repo UND im Environment "production" dürfen die Rolle annehmen.
    # Ein Pull Request aus einem Fork bekommt sie also nie.
    # Format "immutable subject": repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:ENV
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${local.github_owner}@${var.github_owner_id}/${local.github_repo_name}@${var.github_repo_id}:environment:${var.github_environment}"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name                 = "expense-api-github-deploy"
  assume_role_policy   = data.aws_iam_policy_document.github_assume.json
  max_session_duration = 3600
}

# Least Privilege: Die Pipeline darf genau ein Skript-Dokument auf genau einem Server ausführen.
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid     = "RunDeployScriptOnAppServer"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_instance.app.arn,
      "arn:aws:ssm:${var.region}::document/AWS-RunShellScript",
    ]
  }

  statement {
    sid       = "ReadCommandResults"
    actions   = ["ssm:GetCommandInvocation"]
    resources = ["*"] # diese Aktion unterstützt keine Einschränkung auf Ressourcen
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "deploy-via-ssm"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.github_deploy.json
}

locals {
  github_owner     = split("/", var.github_repo)[0]
  github_repo_name = split("/", var.github_repo)[1]
}
