resource "aws_lambda_function" "app" {
  for_each      = toset(var.function_name)
  region        = var.region
  function_name = each.value
  role          = var.lambda_role_arn
  package_type  = "Image"
  image_uri     = var.container_image_uri[each.key]
  memory_size   = var.memory_size
  timeout       = var.timeout

  environment {
    variables = {
      CORS_ORIGINS  = var.cors_origins
      DATABASE_PATH = var.database_path
      JWT_SECRET    = var.jwt_secret
      QUICKWIT_URL  = var.quickwit_url
      BASE_PATH     = var.base_path
    }
  }
}

# Lambda Function URLs are not available in every region (ap-southeast-7 is one
# of them — CreateFunctionUrlConfig returns AccessDenied there), so each function
# is exposed through its own API Gateway HTTP API instead.
resource "aws_apigatewayv2_api" "app" {
  for_each      = toset(var.function_name)
  name          = "${each.value}-api"
  protocol_type = "HTTP"

  cors_configuration {
    allow_credentials = true
    allow_origins     = [var.cors_origins]
    allow_methods     = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
    allow_headers     = ["*"]
    expose_headers    = ["keep-alive", "date"]
    max_age           = 86400
  }
}

resource "aws_apigatewayv2_stage" "app" {
  for_each    = toset(var.function_name)
  api_id      = aws_apigatewayv2_api.app[each.key].id
  name        = "$default"
  auto_deploy = true
}

resource "aws_apigatewayv2_integration" "app" {
  for_each = aws_lambda_function.app

  api_id                 = aws_apigatewayv2_api.app[each.key].id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.app[each.key].invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "app" {
  for_each = aws_lambda_function.app

  api_id    = aws_apigatewayv2_api.app[each.key].id
  route_key = "ANY /{proxy+}"
  target    = "integrations/${aws_apigatewayv2_integration.app[each.key].id}"
}

resource "aws_lambda_permission" "allow_apigw_invoke" {
  for_each = aws_lambda_function.app

  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.app[each.key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.app[each.key].execution_arn}/*/*"

  depends_on = [aws_lambda_function.app]
}