policytest {
  targets = ["event_grid.policy.hcl"]
}

# What the module builds for a topic when only the required inputs are given.
resource "azurerm_eventgrid_topic" "module_defaults" {
  attrs = {
    local_auth_enabled = false
  }
}

resource "azurerm_eventgrid_topic" "access_keys_on" {
  expect_failure = true
  attrs = {
    local_auth_enabled = true
  }
}

# What the module builds for a domain when only the required inputs are given.
resource "azurerm_eventgrid_domain" "module_defaults" {
  attrs = {
    local_auth_enabled = false
  }
}

resource "azurerm_eventgrid_domain" "access_keys_on" {
  expect_failure = true
  attrs = {
    local_auth_enabled = true
  }
}

# The patches the module writes for a topic and a domain when only the required inputs are given.
resource "azapi_update_resource" "module_defaults_topic" {
  attrs = {
    type = "Microsoft.EventGrid/topics@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.2" } }
  }
}

resource "azapi_update_resource" "module_defaults_domain" {
  attrs = {
    type = "Microsoft.EventGrid/domains@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.2" } }
  }
}

resource "azapi_update_resource" "topic_tls_1_3" {
  attrs = {
    type = "Microsoft.EventGrid/topics@2026-06-15-preview"
    body = { properties = { minimumTlsVersionAllowed = "1.3" } }
  }
}

resource "azapi_update_resource" "topic_tls_1_0" {
  expect_failure = true
  attrs = {
    type = "Microsoft.EventGrid/topics@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.0" } }
  }
}

resource "azapi_update_resource" "domain_tls_1_1" {
  expect_failure = true
  attrs = {
    type = "Microsoft.EventGrid/domains@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.1" } }
  }
}

# Azure takes the type in any case, and so does the policy.
resource "azapi_update_resource" "type_in_lower_case" {
  expect_failure = true
  attrs = {
    type = "microsoft.eventgrid/topics@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.0" } }
  }
}

# A patch of something else leaves the TLS version as it was.
resource "azapi_update_resource" "topic_patch_without_tls" {
  attrs = {
    type = "Microsoft.EventGrid/topics@2025-02-15"
    body = { properties = { publicNetworkAccess = "Disabled" } }
  }
}

# Other resources are left alone, even when they have a property of the same name.
resource "azapi_update_resource" "partner_namespace" {
  attrs = {
    type = "Microsoft.EventGrid/partnerNamespaces@2025-02-15"
    body = { properties = { minimumTlsVersionAllowed = "1.0" } }
  }
}
