variable "region" {
  description = "AWS-Region"
  type        = string
  default     = "eu-north-1"
}

variable "instance_type" {
  description = "EC2-Instanztyp (ARM/Graviton, passt zum Image aus der Pipeline)"
  type        = string
  default     = "t4g.small"
}

variable "github_repo" {
  description = "GitHub-Repo (owner/name), das per OIDC deployen darf"
  type        = string
  default     = "Konraddp/expense-api"
}

# Unveränderliche IDs von GitHub (öffentlich, nicht geheim):
#   gh api /repos/Konraddp/expense-api --jq '"owner_id=\(.owner.id) repo_id=\(.id)"'
# Neue Repos (ab 15.07.2026) tragen sie im OIDC-"sub"-Claim. Damit ist die Rolle an genau
# dieses Repo gebunden, auch wenn jemand später ein gleichnamiges Repo anlegt.
variable "github_owner_id" {
  description = "Numerische, unveränderliche ID des Repo-Owners"
  type        = string
  default     = "133505588"
}

variable "github_repo_id" {
  description = "Numerische, unveränderliche ID des Repos"
  type        = string
  default     = "1480658018"
}

variable "github_environment" {
  description = "GitHub-Environment des Deploy-Jobs; nur Jobs in diesem Environment bekommen die Rolle"
  type        = string
  default     = "production"
}

variable "allowed_http_cidrs" {
  description = "IP-Bereiche, die Port 80 erreichen dürfen (z. B. [\"203.0.113.7/32\"] für nur deine IP)"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "compose_version" {
  description = "Version des Docker-Compose-Plugins auf dem Server"
  type        = string
  default     = "v5.8.1"
}
