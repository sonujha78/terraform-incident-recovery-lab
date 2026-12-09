variable "project_name" {
  description = "Project label applied to every resource, used for safe cleanup"
  type        = string
  default     = "terraform-incident-recovery-lab"
}

variable "rustfs_image" {
  description = "RustFS image, pinned by digest (verified with a smoke test)"
  type        = string
  default     = "rustfs/rustfs@sha256:69bd3c4d8d79b74723bfd68c9fbd9085155d4d4b44a5a136d87502f3075cc68c"
}

variable "state_port" {
  description = "Host port (127.0.0.1) for the S3 API"
  type        = number
  default     = 9000
}

variable "console_port" {
  description = "Host port (127.0.0.1) for the web console"
  type        = number
  default     = 9001
}

variable "bucket_name" {
  description = "Bucket that holds Terraform state"
  type        = string
  default     = "tfstate"
}

variable "access_key" {
  description = "Access key for the state backend"
  type        = string
  default     = "irlabadmin"
}
