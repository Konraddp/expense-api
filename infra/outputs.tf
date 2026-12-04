output "instance_id" {
  value = aws_instance.app.id
}

output "app_url" {
  value = "http://${aws_instance.app.public_ip}"
}

output "deploy_role_arn" {
  value = aws_iam_role.github_deploy.arn
}

# Fertige Befehle, um die Werte als GitHub-Variablen (keine Secrets: nichts davon ist geheim) zu setzen.
output "github_setup" {
  value = <<-EOT
    gh variable set AWS_REGION        --repo ${var.github_repo} --body ${var.region}
    gh variable set AWS_INSTANCE_ID   --repo ${var.github_repo} --body ${aws_instance.app.id}
    gh variable set AWS_DEPLOY_ROLE_ARN --repo ${var.github_repo} --body ${aws_iam_role.github_deploy.arn}
    gh variable set APP_URL           --repo ${var.github_repo} --body http://${aws_instance.app.public_ip}
  EOT
}
