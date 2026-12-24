# The secure defaults of this module's Event Grid topics and domains. In an HCP Terraform or Terraform Enterprise
# policy set they check every azurerm_eventgrid_topic and azurerm_eventgrid_domain in a plan, and every
# azapi_update_resource that sets the TLS version of a Microsoft.EventGrid/topics or Microsoft.EventGrid/domains.
policy {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
    azapi = {
      source  = "azure/azapi"
      version = ">= 2.0.0, < 3.0.0"
    }
  }
}

resource_policy "azurerm_eventgrid_topic" "access_keys_off" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.local_auth_enabled == false
    error_message = "Set local_auth_enabled to false, so that the topic's access keys stop working and publishers sign in with Microsoft Entra ID."
  }
}

resource_policy "azurerm_eventgrid_domain" "access_keys_off" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.local_auth_enabled == false
    error_message = "Set local_auth_enabled to false, so that the domain's access keys stop working and publishers sign in with Microsoft Entra ID."
  }
}

resource_policy "azapi_update_resource" "event_grid_old_tls_refused" {
  enforcement_level = "advisory"

  # Topics and domains, in any case. A patch that leaves the TLS version out does not change it, so there
  # is nothing to check.
  filter = core::anytrue([
    for type in ["microsoft.eventgrid/topics@", "microsoft.eventgrid/domains@"] : core::startswith(core::lower(attrs.type), type)
  ]) ? core::try(attrs.body.properties.minimumTlsVersionAllowed, null) != null : false

  locals {
    minimum_tls = core::try(attrs.body.properties.minimumTlsVersionAllowed, "")
  }

  enforce {
    condition     = local.minimum_tls == "1.2" || local.minimum_tls == "1.3"
    error_message = "Set minimumTlsVersionAllowed to 1.2 or later (minimum_tls_version in the Libre DevOps module), so that publishers cannot connect with TLS 1.0 or 1.1."
  }
}
