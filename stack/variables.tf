variable "project_name" {
  description = "Project label applied to every resource, used for safe cleanup"
  type        = string
  default     = "terraform-incident-recovery-lab"
}

variable "env" {
  description = "Environment name, used in every resource name"
  type        = string
  default     = "dev"
}

variable "app_node_count" {
  description = "Number of app nodes"
  type        = number
  default     = 2

  validation {
    condition     = var.app_node_count >= 1 && var.app_node_count <= 4
    error_message = "app_node_count must be between 1 and 4."
  }
}

variable "proxy_port" {
  description = "Host port (127.0.0.1) for the proxy"
  type        = number
  default     = 8085
}

variable "release_version" {
  description = "Release label shown by every app node"
  type        = string
  default     = "v1.0.0"
}

variable "release_healthy" {
  description = "Set to false to simulate a broken release (used by INC-09)"
  type        = bool
  default     = true
}

variable "migration_ok" {
  description = "Set to false to make the database migration step fail (used by INC-05)"
  type        = bool
  default     = true
}

variable "app_memory_mb" {
  description = "Memory limit of each app node in MB (also the swap limit, so swap stays off)"
  type        = number
  default     = 64
}
