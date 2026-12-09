output "application_github_variables" {
  value = {
    API_BASE_URL            = "https://${azurerm_function_app_flex_consumption.beta.default_hostname}/api"
    AZURE_TENANT_ID         = var.operational_tenant_id
    AZURE_SUBSCRIPTION_ID   = var.subscription_id
    AZURE_DEPLOY_CLIENT_ID  = azurerm_user_assigned_identity.deploy.client_id
    AZURE_FUNCTION_APP_NAME = azurerm_function_app_flex_consumption.beta.name
  }
}

output "sql_bootstrap" {
  value = {
    server_fqdn           = azurerm_mssql_server.beta.fully_qualified_domain_name
    database_name         = var.sql_database_name
    runtime_identity_name = azurerm_user_assigned_identity.runtime.name
    runtime_principal_id  = azurerm_user_assigned_identity.runtime.principal_id
    runtime_client_id     = azurerm_user_assigned_identity.runtime.client_id
  }
}

output "table_storage_import" {
  value = {
    table_endpoint       = azurerm_storage_account.function.primary_table_endpoint
    table_name           = azapi_resource.wordle_table.name
    table_resource_id    = azapi_resource.wordle_table.id
    storage_account_name = azurerm_storage_account.function.name
  }
}
