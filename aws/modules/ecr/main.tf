resource "aws_ecr_repository" "this" {
  for_each             = toset(var.ecr_name)
  region               = var.region
  name                 = each.value
  image_tag_mutability = var.image_mutability
  force_delete         = var.force_destroy

  image_scanning_configuration {
    scan_on_push = true
  }
}
