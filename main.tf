locals {
  prefix = "wordle-team-it-${var.environment}"
  tags   = { environment = var.environment, project = "wordle-team-it" }
}

data "azurerm_resource_group" "beta" {
  name = var.resource_group_name
}

resource "azurerm_virtual_network" "beta" {
  name                = "${local.prefix}-vnet"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  address_space       = [var.vnet_address_space]
  tags                = local.tags
}

resource "azurerm_subnet" "integration" {
  name                 = "flex-integration"
  resource_group_name  = data.azurerm_resource_group.beta.name
  virtual_network_name = azurerm_virtual_network.beta.name
  address_prefixes     = [var.integration_subnet_prefix]
  service_endpoints    = ["Microsoft.Sql"]

  delegation {
    name = "flex"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_storage_account" "function" {
  name                            = var.storage_account_name
  resource_group_name             = data.azurerm_resource_group.beta.name
  location                        = data.azurerm_resource_group.beta.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags
}

resource "azurerm_storage_container" "deployment" {
  name                  = "function-deployment"
  storage_account_id    = azurerm_storage_account.function.id
  container_access_type = "private"
}

resource "azapi_resource" "wordle_table" {
  type      = "Microsoft.Storage/storageAccounts/tableServices/tables@2023-05-01"
  name      = "WordleTeamsV1"
  parent_id = "${azurerm_storage_account.function.id}/tableServices/default"
}

resource "azapi_resource" "daily_table" {
  type      = "Microsoft.Storage/storageAccounts/tableServices/tables@2023-05-01"
  name      = "WordleDailySolutionsV1"
  parent_id = "${azurerm_storage_account.function.id}/tableServices/default"
}

resource "azurerm_user_assigned_identity" "runtime" {
  name                = "${local.prefix}-runtime"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "runtime_storage" {
  for_each             = toset(["Storage Blob Data Owner", "Storage Table Data Contributor"])
  scope                = azurerm_storage_account.function.id
  role_definition_name = each.value
  principal_id         = azurerm_user_assigned_identity.runtime.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_mssql_server" "beta" {
  name                          = var.sql_server_name
  resource_group_name           = data.azurerm_resource_group.beta.name
  location                      = data.azurerm_resource_group.beta.location
  version                       = "12.0"
  minimum_tls_version           = "1.2"
  public_network_access_enabled = true
  tags                          = local.tags

  azuread_administrator {
    login_username              = var.sql_admin_login
    object_id                   = var.sql_admin_object_id
    tenant_id                   = var.operational_tenant_id
    azuread_authentication_only = true
  }
}

resource "azurerm_mssql_virtual_network_rule" "integration" {
  name      = "flex-integration"
  server_id = azurerm_mssql_server.beta.id
  subnet_id = azurerm_subnet.integration.id
}

resource "azapi_resource" "database" {
  type      = "Microsoft.Sql/servers/databases@2023-08-01"
  name      = var.sql_database_name
  parent_id = azurerm_mssql_server.beta.id
  location  = data.azurerm_resource_group.beta.location
  body = {
    sku = {
      name     = "GP_S_Gen5"
      tier     = "GeneralPurpose"
      family   = "Gen5"
      capacity = 2
    }
    properties = {
      createMode                       = "Default"
      maxSizeBytes                     = 34359738368
      requestedBackupStorageRedundancy = "Local"
      useFreeLimit                     = true
      freeLimitExhaustionBehavior      = "AutoPause"
    }
  }
}

resource "azurerm_log_analytics_workspace" "beta" {
  name                = "${local.prefix}-logs"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = 0.1
  tags                = local.tags
}

resource "azurerm_application_insights" "beta" {
  name                = "${local.prefix}-insights"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  workspace_id        = azurerm_log_analytics_workspace.beta.id
  application_type    = "web"
  sampling_percentage = 20
  tags                = local.tags
}

resource "azurerm_service_plan" "beta" {
  name                = "${local.prefix}-plan"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = local.tags
}

resource "azurerm_function_app_flex_consumption" "beta" {
  name                              = var.function_app_name
  resource_group_name               = data.azurerm_resource_group.beta.name
  location                          = data.azurerm_resource_group.beta.location
  service_plan_id                   = azurerm_service_plan.beta.id
  storage_container_type            = "blobContainer"
  storage_container_endpoint        = "${azurerm_storage_account.function.primary_blob_endpoint}${azurerm_storage_container.deployment.name}"
  storage_authentication_type       = "UserAssignedIdentity"
  storage_user_assigned_identity_id = azurerm_user_assigned_identity.runtime.id
  runtime_name                      = "node"
  runtime_version                   = "22"
  maximum_instance_count            = 40
  instance_memory_in_mb             = 2048
  virtual_network_subnet_id         = azurerm_subnet.integration.id
  https_only                        = true
  tags                              = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.runtime.id]
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.beta.connection_string
    cors {
      allowed_origins = setunion(toset([var.pages_origin]), var.pages_additional_origins)
    }
  }

  app_settings = {
    AzureWebJobsStorage__accountName = azurerm_storage_account.function.name
    AzureWebJobsStorage__credential  = "managedidentity"
    AzureWebJobsStorage__clientId    = azurerm_user_assigned_identity.runtime.client_id
    WORDLE_DAILY_TABLE_NAME          = azapi_resource.daily_table.name
    WORDLE_TABLE_ENDPOINT            = azurerm_storage_account.function.primary_table_endpoint
    WORDLE_TABLE_NAME                = azapi_resource.wordle_table.name
    WORDLE_TABLE_CLIENT_ID           = azurerm_user_assigned_identity.runtime.client_id
    SQL_SERVER_FQDN                  = azurerm_mssql_server.beta.fully_qualified_domain_name
    SQL_DATABASE_NAME                = var.sql_database_name
    SQL_MANAGED_IDENTITY_CLIENT_ID   = azurerm_user_assigned_identity.runtime.client_id
  }

  depends_on = [azurerm_role_assignment.runtime_storage]
}

resource "azurerm_user_assigned_identity" "deploy" {
  name                = "${local.prefix}-github-deploy"
  resource_group_name = data.azurerm_resource_group.beta.name
  location            = data.azurerm_resource_group.beta.location
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "deploy" {
  name                      = "github-${var.environment}"
  user_assigned_identity_id = azurerm_user_assigned_identity.deploy.id
  issuer                    = "https://token.actions.githubusercontent.com"
  audience                  = ["api://AzureADTokenExchange"]
  subject                   = var.application_oidc_subject
}

resource "azurerm_role_assignment" "deploy_function" {
  scope                = azurerm_function_app_flex_consumption.beta.id
  role_definition_name = "Website Contributor"
  principal_id         = azurerm_user_assigned_identity.deploy.principal_id
  principal_type       = "ServicePrincipal"
}