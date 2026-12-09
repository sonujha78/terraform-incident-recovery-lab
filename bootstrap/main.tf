locals {
  labels = {
    project    = var.project_name
    role       = "state-backend"
    managed-by = "terraform"
  }
}

resource "random_password" "secret" {
  length  = 24
  special = false
}

# keep_locally: destroy never removes the shared image
resource "docker_image" "rustfs" {
  name         = var.rustfs_image
  keep_locally = true
}

resource "docker_volume" "state_data" {
  name = "irlab-state-data"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_container" "rustfs" {
  name          = "irlab-state"
  image         = docker_image.rustfs.image_id
  restart       = "unless-stopped"
  must_run      = true
  memory        = 1024
  memory_swap   = 1024
  security_opts = ["no-new-privileges:true"]
  command       = ["/data"]

  env = [
    "RUSTFS_ACCESS_KEY=${var.access_key}",
    "RUSTFS_SECRET_KEY=${random_password.secret.result}",
    "RUSTFS_ADDRESS=:9000",
    "RUSTFS_CONSOLE_ADDRESS=:9001",
    "RUSTFS_CONSOLE_ENABLE=true",
  ]

  volumes {
    volume_name    = docker_volume.state_data.name
    container_path = "/data"
  }

  ports {
    internal = 9000
    external = var.state_port
    ip       = "127.0.0.1"
  }

  ports {
    internal = 9001
    external = var.console_port
    ip       = "127.0.0.1"
  }

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# Create the bucket and turn versioning on. The AWS CLI runs in a throwaway container.
resource "terraform_data" "bucket" {
  triggers_replace = [docker_container.rustfs.id, var.bucket_name]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]

    environment = {
      AWS_ACCESS_KEY_ID     = var.access_key
      AWS_SECRET_ACCESS_KEY = random_password.secret.result
      AWS_DEFAULT_REGION    = "us-east-1"
      ENDPOINT              = "http://127.0.0.1:${var.state_port}"
      BUCKET                = var.bucket_name
    }

    command = <<-EOT
      set -euo pipefail
      for i in $(seq 1 30); do
        curl -fsS "$ENDPOINT/health" >/dev/null 2>&1 && break
        sleep 1
      done
      aws() {
        docker run --rm --network host \
          -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_DEFAULT_REGION \
          amazon/aws-cli --endpoint-url "$ENDPOINT" "$@"
      }
      aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null || aws s3api create-bucket --bucket "$BUCKET"
      aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
      aws s3api get-bucket-versioning --bucket "$BUCKET"
    EOT
  }
}

# Credentials for the stack and the scripts. Git-ignored, never committed.
resource "local_file" "state_env" {
  content = <<-EOT
    export AWS_ACCESS_KEY_ID=${var.access_key}
    export AWS_SECRET_ACCESS_KEY=${random_password.secret.result}
    export AWS_DEFAULT_REGION=us-east-1
    export STATE_ENDPOINT=http://127.0.0.1:${var.state_port}
    export STATE_BUCKET=${var.bucket_name}
  EOT

  filename        = "${path.module}/../.state.env"
  file_permission = "0600"
}

output "state_endpoint" {
  value = "http://127.0.0.1:${var.state_port}"
}

output "console_url" {
  value = "http://127.0.0.1:${var.console_port}"
}

output "bucket" {
  value = var.bucket_name
}

output "credentials_file" {
  value = "../.state.env (git-ignored)"
}
