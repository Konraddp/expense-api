terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Für ein Ein-Personen-Lernprojekt liegt der State lokal (terraform.tfstate, nicht im Git).
  # Im Team gehört er in ein Remote Backend (z. B. S3 mit Locking), damit alle denselben Stand sehen.
}

provider "aws" {
  region = var.region

  # Jede Ressource bekommt diese Tags: In der Kostenübersicht sieht man sofort,
  # was zu diesem Projekt gehört.
  default_tags {
    tags = {
      Project   = "expense-api"
      ManagedBy = "terraform"
    }
  }
}
