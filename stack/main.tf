locals {
  prefix = "irlab-${var.env}"

  labels = {
    project    = var.project_name
    env        = var.env
    managed-by = "terraform"
  }
}

resource "docker_network" "net" {
  name = "${local.prefix}-net"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# keep_locally: destroy never removes shared public images
resource "docker_image" "nginx" {
  name         = "nginx:1.27-alpine"
  keep_locally = true
}

resource "docker_image" "postgres" {
  name         = "postgres:16-alpine"
  keep_locally = true
}

# ---------------- app nodes ----------------
resource "docker_container" "app" {
  count         = var.app_node_count
  name          = "${local.prefix}-app-${count.index + 1}"
  hostname      = "app-${count.index + 1}"
  image         = docker_image.nginx.image_id
  restart       = "unless-stopped"
  must_run      = true
  memory        = var.app_memory_mb
  memory_swap   = var.app_memory_mb
  security_opts = ["no-new-privileges:true"]

  env = ["API_TOKEN=${random_password.api_token.result}"]

  upload {
    file = "/etc/nginx/conf.d/default.conf"
    content = templatefile("${path.module}/templates/nginx-app.conf.tftpl", {
      healthy = var.release_healthy
      release = var.release_version
    })
  }

  upload {
    file = "/usr/share/nginx/html/index.html"
    content = templatefile("${path.module}/templates/index.html.tftpl", {
      release = var.release_version
      node    = "app-${count.index + 1}"
    })
  }

  healthcheck {
    test         = ["CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1/health"]
    interval     = "10s"
    timeout      = "3s"
    retries      = 3
    start_period = "5s"
  }

  networks_advanced {
    name    = docker_network.net.name
    aliases = ["app-pool"]
  }

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# ---------------- proxy ----------------
resource "docker_container" "proxy" {
  name          = "${local.prefix}-proxy"
  hostname      = "proxy"
  image         = docker_image.nginx.image_id
  restart       = "unless-stopped"
  must_run      = true
  memory        = 64
  memory_swap   = 64
  security_opts = ["no-new-privileges:true"]

  depends_on = [docker_container.app]

  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = file("${path.module}/templates/nginx-proxy.conf.tftpl")
  }

  healthcheck {
    test         = ["CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1/health"]
    interval     = "10s"
    timeout      = "3s"
    retries      = 3
    start_period = "5s"
  }

  ports {
    internal = 80
    external = var.proxy_port
    ip       = "127.0.0.1"
  }

  networks_advanced {
    name = docker_network.net.name
  }

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# ---------------- database (protected) ----------------
resource "random_password" "db" {
  length  = 20
  special = false
}

resource "docker_volume" "db_data" {
  name = "${local.prefix}-db-data"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_container" "database" {
  name          = "${local.prefix}-db"
  hostname      = "db"
  image         = docker_image.postgres.image_id
  restart       = "unless-stopped"
  must_run      = true
  memory        = 256
  memory_swap   = 256
  security_opts = ["no-new-privileges:true"]

  env = [
    "POSTGRES_USER=app",
    "POSTGRES_DB=orders",
    "POSTGRES_PASSWORD=${random_password.db.result}",
  ]

  # TCP check: the temporary init server listens on the socket only
  healthcheck {
    test         = ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U app -d orders"]
    interval     = "10s"
    timeout      = "3s"
    retries      = 5
    start_period = "10s"
  }

  volumes {
    volume_name    = docker_volume.db_data.name
    container_path = "/var/lib/postgresql/data"
  }

  networks_advanced {
    name = docker_network.net.name
  }

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Baseline data so incidents can prove whether data survived
resource "terraform_data" "seed" {
  triggers_replace = [docker_container.database.id]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      for i in $(seq 1 60); do
        docker exec ${docker_container.database.name} pg_isready -h 127.0.0.1 -U app -d orders >/dev/null 2>&1 && break
        sleep 1
      done
      docker exec -i ${docker_container.database.name} psql -U app -d orders -v ON_ERROR_STOP=1 <<'SQL'
      CREATE TABLE IF NOT EXISTS orders (id serial PRIMARY KEY, item text NOT NULL, created_at timestamptz DEFAULT now());
      INSERT INTO orders (item) SELECT 'order-' || g FROM generate_series(1,5) g WHERE NOT EXISTS (SELECT 1 FROM orders);
      SQL
    EOT
  }
}

# Release step: runs a database migration after the app nodes are deployed.
# If it fails, Terraform marks it tainted and the apply stops halfway.
resource "terraform_data" "migrate" {
  triggers_replace = [var.release_version]
  depends_on       = [docker_container.app, terraform_data.seed]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]

    environment = {
      MIGRATION_OK = tostring(var.migration_ok)
      RELEASE      = var.release_version
    }

    command = <<-EOT
      set -euo pipefail
      echo "running migration for release $RELEASE"
      if [ "$MIGRATION_OK" != "true" ]; then
        echo "migration failed: relation orders_v2 does not exist" >&2
        exit 1
      fi
      docker exec -i ${docker_container.database.name} psql -U app -d orders -v ON_ERROR_STOP=1 \
        -c "ALTER TABLE orders ADD COLUMN IF NOT EXISTS release text"
    EOT
  }
}

moved {
  from = docker_container.db
  to   = docker_container.database
}

# Token given to every app node. Rotating it is a planned operation (INC-07).
resource "random_password" "api_token" {
  length  = 32
  special = false
}
