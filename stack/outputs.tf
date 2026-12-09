output "proxy_url" {
  value = "http://127.0.0.1:${var.proxy_port}"
}

output "app_nodes" {
  value = docker_container.app[*].name
}

output "db_container" {
  value = docker_container.db.name
}

output "db_password" {
  value     = random_password.db.result
  sensitive = true
}
