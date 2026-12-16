module "vpc" {
  source = "../../modules/vpc"

  vpc_name   = var.vpc_name
  cidr_block = var.cidr_block
  subnet     = var.subnet
  gateway    = var.gateway
}

# Global region
module "iam" {
  source = "../../modules/iam"

  role_name = var.role_name
}

# module "ecr" {
#   source = "../../modules/ecr"
#
#   region        = var.aws_region
#   ecr_name      = var.ecr_name
#   force_destroy = true
# }

module "acm" {
  source = "../../modules/acm"

  region                    = "us-east-1"
  domain                    = var.domain_name
  subject_alternative_names = var.subject_alternative_names
  cloudflare_zone_id        = var.cloudflare_zone_id
}

module "s3" {
  source = "../../modules/s3"

  region              = var.aws_region
  bucket_name         = var.bucket_name
  force_destroy       = false
  s3_distribution_arn = module.cloudfront.distribution_arn
}

# Global region
module "cloudfront" {
  source = "../../modules/cloudfront"

  distribution_name           = var.distribution_name
  bucket_regional_domain_name = module.s3.bucket_regional_domain_name
  certificate_arn             = module.acm.certificate_arn
  domain_name                 = var.app_domain_name
  # Lambda module is disabled — the API is served by the K3s ingress (Gin), so the
  # API origin points there. When re-enabling Lambda, switch back to:
  #   api_proxy_target = replace(replace(module.lambda.api_gateway_urls["backend"], "https://", ""), "/", "")
  api_proxy_target      = var.k3s_origin_domain # API_PROXY_TARGET
  primary_origin_domain = var.k3s_origin_domain
  cloudflare_zone_id    = var.cloudflare_zone_id
  aws_access_key        = var.aws_access_key
  aws_secret_key        = var.aws_secret_key
}

# module "lambda" {
#   source = "../../modules/lambda"
#
#   region              = var.aws_region
#   function_name       = var.function_name
#   lambda_role_arn     = module.iam.lambda_role_arn
#   container_image_uri = {
#     frontend = "${module.ecr.ecr_repository_urls["frontend"]}:${var.container_image_tag}"
#     backend  = "${module.ecr.ecr_repository_urls["backend"]}:${var.container_image_tag}"
#   }
#   cors_origins        = var.cors_origins
#   jwt_secret          = var.jwt_secret
#   database_path       = var.database_path
#   quickwit_url        = var.quickwit_url
#   base_path           = var.base_path
#   memory_size         = var.memory_size
#   timeout             = var.timeout
# }
