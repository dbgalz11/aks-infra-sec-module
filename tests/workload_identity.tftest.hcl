# modules/workload-identity, run through the root's test command.

mock_provider "azurerm" {
  override_during = plan
}

variables {
  name                = "id-app-example"
  resource_group_name = "rg-example"
  location            = "eastus2"
  oidc_issuer_url     = "https://example.invalid/00000000-0000-0000-0000-000000000000/"
  service_accounts = [
    { namespace = "app", name = "api" },
    { namespace = "app", name = "worker" },
  ]
}

run "one_credential_per_service_account" {
  command = plan

  module {
    source = "./modules/workload-identity"
  }

  assert {
    condition     = length(azurerm_federated_identity_credential.this) == 2
    error_message = "Each service account must get one federated credential."
  }

  assert {
    condition = (
      azurerm_federated_identity_credential.this["app/api"].subject == "system:serviceaccount:app:api" &&
      azurerm_federated_identity_credential.this["app/worker"].subject == "system:serviceaccount:app:worker"
    )
    error_message = "Each subject must be exactly system:serviceaccount:<namespace>:<name>."
  }

  assert {
    condition     = alltrue([for c in azurerm_federated_identity_credential.this : c.audience == tolist(["api://AzureADTokenExchange"])])
    error_message = "The audience must be api://AzureADTokenExchange."
  }

  assert {
    condition     = issensitive(output.client_id)
    error_message = "client_id must be sensitive."
  }
}

run "refuses_no_service_accounts" {
  command = plan
  module {
    source = "./modules/workload-identity"
  }
  variables {
    service_accounts = []
  }
  expect_failures = [var.service_accounts]
}

run "refuses_more_than_twenty" {
  command = plan
  module {
    source = "./modules/workload-identity"
  }
  variables {
    service_accounts = [for i in range(21) : { namespace = "app", name = "sa${i}" }]
  }
  expect_failures = [var.service_accounts]
}

run "refuses_a_bad_namespace" {
  command = plan
  module {
    source = "./modules/workload-identity"
  }
  variables {
    service_accounts = [{ namespace = "App_Team", name = "api" }]
  }
  expect_failures = [var.service_accounts]
}

run "refuses_an_http_issuer" {
  command = plan
  module {
    source = "./modules/workload-identity"
  }
  variables {
    oidc_issuer_url = "http://example.invalid/"
  }
  expect_failures = [var.oidc_issuer_url]
}
