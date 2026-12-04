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
