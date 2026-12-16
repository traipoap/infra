variable "region" {
  type        = string
  description = "Region for this project"
}

variable "function_name" {
  type        = list(string)
  description = "Function name"
}

variable "lambda_role_arn" {
  type        = string
  description = "ARN of the IAM execution role for the Lambda function"
}

variable "container_image_uri" {
  type        = map(string)
  description = "Map of function name -> ECR image URI (e.g., { frontend = \".../frontend:tag\", backend = \".../backend:tag\" })"
}

variable "cors_origins" {
  type        = string
  description = "URL to Backend"
}

variable "jwt_secret" {
  type        = string
  description = "JWT for Backend"
}

variable "database_path" {
  type        = string
  description = "SQLite path inside the Lambda container"
}

variable "quickwit_url" {
  type    = string
  default = "The backend app use to access to searcher"
}

variable "base_path" {
  type        = string
  description = "Base path for the Lambda function"
}

variable "memory_size" {
  type        = number
  default     = 128
  description = "Lambda function memory allocation in MB (multiple of 64, 128-10240)"
}

variable "timeout" {
  type        = number
  default     = 10
  description = "Lambda function timeout in seconds (max 900)"
}
