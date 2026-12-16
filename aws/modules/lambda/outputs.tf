output "api_gateway_urls" {
  description = "Map of function name -> API Gateway HTTP API invoke URL (Function URLs are unavailable in some regions such as ap-southeast-7)."
  value       = { for name in var.function_name : name => aws_apigatewayv2_stage.app[name].invoke_url }
}