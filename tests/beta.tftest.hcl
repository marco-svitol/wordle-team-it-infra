mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      location = "italynorth"
    }
  }
}
mock_provider "azapi" {}

variables {
  subscription_id          = "11111111-1111-1111-1111-111111111111"
  operational_tenant_id    = "22222222-2222-2222-2222-222222222222"
  resource_group_name      = "rg-wordle-beta"
  storage_account_name     = "wordleteamitteststorage"
  function_app_name        = "wordle-team-it-test-function"
  application_oidc_subject = "repo:example-owner/example-repository:environment:beta"
}

run "beta_plan" {
  command = plan

  assert {
    condition = alltrue([
      azurerm_virtual_network.beta.resource_group_name == "rg-wordle-beta" && azurerm_virtual_network.beta.location == "italynorth",
      azurerm_subnet.integration.resource_group_name == "rg-wordle-beta",
      azurerm_storage_account.function.resource_group_name == "rg-wordle-beta" && azurerm_storage_account.function.location == "italynorth",
      azurerm_user_assigned_identity.runtime.resource_group_name == "rg-wordle-beta" && azurerm_user_assigned_identity.runtime.location == "italynorth",
      azurerm_log_analytics_workspace.beta.resource_group_name == "rg-wordle-beta" && azurerm_log_analytics_workspace.beta.location == "italynorth",
      azurerm_application_insights.beta.resource_group_name == "rg-wordle-beta" && azurerm_application_insights.beta.location == "italynorth",
      azurerm_service_plan.beta.resource_group_name == "rg-wordle-beta" && azurerm_service_plan.beta.location == "italynorth",
      azurerm_function_app_flex_consumption.beta.resource_group_name == "rg-wordle-beta" && azurerm_function_app_flex_consumption.beta.location == "italynorth",
      azurerm_user_assigned_identity.deploy.resource_group_name == "rg-wordle-beta" && azurerm_user_assigned_identity.deploy.location == "italynorth",
    ])
    error_message = "Beta resources must use the existing resource group's name and location."
  }

  assert {
    condition = alltrue([
      azapi_resource.wordle_table.name == "WordleTeamsV1",
      azapi_resource.daily_table.name == "WordleDailySolutionsV1",
      azurerm_function_app_flex_consumption.beta.app_settings["WORDLE_DAILY_TABLE_NAME"] == "WordleDailySolutionsV1",
      azurerm_function_app_flex_consumption.beta.app_settings["WORDLE_TABLE_NAME"] == "WordleTeamsV1",
      azurerm_role_assignment.runtime_storage["Storage Table Data Contributor"].role_definition_name == "Storage Table Data Contributor",
    ])
    error_message = "The Function must use the provisioned table with its managed identity."
  }

  assert {
    condition = alltrue([
      for key in keys(azurerm_function_app_flex_consumption.beta.app_settings) : !startswith(key, "SQL_")
    ])
    error_message = "The Function must not depend on legacy SQL settings."
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.beta.runtime_name == "node" && azurerm_function_app_flex_consumption.beta.runtime_version == "22" && length(azurerm_function_app_flex_consumption.beta.always_ready) == 0
    error_message = "The Function must use Node 22 without always-ready instances."
  }

  assert {
    condition     = azurerm_federated_identity_credential.deploy.subject == var.application_oidc_subject
    error_message = "The application identity must use the supplied OIDC subject."
  }

  assert {
    condition     = one(one(azurerm_subnet.integration.delegation).service_delegation).name == "Microsoft.App/environments"
    error_message = "Keep the Flex Consumption subnet delegation."
  }
}

run "custom_pages_origin" {
  command = plan

  variables {
    pages_additional_origins = ["https://parole.ilciclaio.it"]
  }

  assert {
    condition = toset(one(one(azurerm_function_app_flex_consumption.beta.site_config).cors).allowed_origins) == toset([
      "https://marco-svitol.github.io", "https://parole.ilciclaio.it",
    ])
    error_message = "The original Pages origin and the custom domain must both be allowed."
  }
}

run "reject_pages_origin_with_path" {
  command = plan

  variables {
    pages_additional_origins = ["https://parole.ilciclaio.it/wordle-team-it"]
  }

  expect_failures = [var.pages_additional_origins]
}

run "reject_empty_application_oidc_subject" {
  command = plan

  variables {
    application_oidc_subject = ""
  }

  expect_failures = [var.application_oidc_subject]
}

run "reject_whitespace_application_oidc_subject" {
  command = plan

  variables {
    application_oidc_subject = "   "
  }

  expect_failures = [var.application_oidc_subject]
}