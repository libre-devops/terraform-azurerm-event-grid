<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure Event Grid

Azure Event Grid custom topics, system topics, domains, and event subscriptions, with one typed
subscription map serving every source, Entra ID first.

[![CI](https://github.com/libre-devops/terraform-azurerm-event-grid/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azurerm-event-grid/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azurerm-event-grid?sort=semver&label=release)](https://github.com/libre-devops/terraform-azurerm-event-grid/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azurerm-event-grid)](./LICENSE)

---

## Overview

Event Grid custom topics, system topics, domains and event subscriptions, as four maps. azurerm
splits subscriptions across two resources and three source kinds; the module gives them one shape:

- **One subscription shape for every source**: each entry in `event_subscriptions` names exactly
  one of `topic`, `system_topic`, or `domain` (from this call) or any subscribable ARM id via
  `scope` (a subscription, resource group, storage account...). System topic subscriptions route
  to their dedicated resource, everything else resolves to a scope on the generic one, and the
  cross-references are validated at plan time so a typo cannot deploy.
- **Exactly one endpoint per subscription**, validated: webhook (with optional AAD auth), Azure
  Function, storage queue, event hub, service bus queue or topic, or hybrid connection.
  `delivery_identity` enables managed identity delivery (the pattern for firewalled targets:
  Event Grid authenticates instead of relying on network reachability).
- **Failure handling is explicit**: typed `retry_policy`, storage blob dead-lettering with its
  own identity, and a `check` that surfaces subscriptions without a dead-letter destination
  (undeliverable events vanish once retries exhaust).
- **The full filter surface, typed**: subject filters plus all nineteen advanced filter
  operators as typed lists, and delivery properties validated as Static-with-value or
  Dynamic-with-source.
- **Entra ID first**: custom topics and domains default `local_auth_enabled = false`, so access
  keys are off and publishers use the EventGrid Data Sender role.
- **TLS 1.2 by default**: the service defaults to TLS 1.0 and azurerm before 5.10.0 has no TLS
  setting, so the module sets `minimumTlsVersionAllowed` through an `azapi_update_resource`
  (api-versions in `topic_tls_api_version` and `domain_tls_api_version`).
- **System-assigned identity by default**: every topic, system topic and domain gets one unless
  `identity` is set; `identity = { type = "None" }` for none, or user-assigned identities with
  `identity_ids`. `delivery_identity`, `dead_letter_identity` and
  `delivery_identity_role_assignments` use the source's system-assigned identity, and the
  `topic_identities`, `system_topic_identities` and `domain_identities` outputs give its principal
  id.

The resource group is passed by id and parsed. Deferred by design: Event Grid namespaces (the
MQTT/pull tier) and partner topics are separate surfaces for separate modules if they earn one.

## Usage

```hcl
module "event_grid" {
  source  = "libre-devops/event-grid/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids["rg-ldo-uks-prd-001"]
  location          = "uksouth"
  tags              = module.tags.tags

  system_topics = {
    "egst-ldo-uks-prd-001" = {
      source_resource_id = module.key_vault.ids["kv-ldo-uks-prd-001"]
      topic_type         = "Microsoft.KeyVault.vaults"
    }
  }

  event_subscriptions = {
    "evgs-secret-rotation" = {
      system_topic         = "egst-ldo-uks-prd-001"
      included_event_types = ["Microsoft.KeyVault.SecretNearExpiry", "Microsoft.KeyVault.SecretExpired"]

      storage_queue_endpoint = {
        storage_account_id = module.storage.ids["saldouksprd001"]
        queue_name         = "secret-rotation"
      }

      delivery_identity = {}

      retry_policy = {
        max_delivery_attempts = 10
        event_time_to_live    = 1440
      }

      storage_blob_dead_letter_destination = {
        storage_account_id          = module.storage.ids["saldouksprd001"]
        storage_blob_container_name = "deadletter"
      }
    }
  }
}
```

The `examples/minimal` stack is one custom topic delivering to a storage queue;
`examples/complete` is the credential-rotation chassis: a Key Vault system topic whose
near-expiry events queue for a rotor with managed identity delivery, explicit retries, and
dead-lettering, alongside a filtered custom-topic fan-out and a domain with domain topics.
`examples/private` is the private tier: private endpoints (with their privatelink DNS zones,
auto-resolved by subresource) on the custom topic, the vault, and both storage subresources;
the topic disables public network access outright, while the vault and storage keep firewalled
public endpoints alongside their private ones, and delivery lands on the deny-by-default storage account via the system topic's resource instance
rule plus managed identity.

## Upgrading from 5.0.x to 5.1.0

**System-assigned identity.** Every topic, system topic and domain now gets a system-assigned
managed identity unless `identity` is set. An existing one that had no identity gets an in-place
update that adds one on the next apply; nothing is replaced. To keep one without an identity, set
`identity = { type = "None" }` on it:

```hcl
topics = {
  "evgt-ldo-uks-prd-001" = {
    identity = { type = "None" }
  }
}
```

`identity.type` is now required. `identity = {}`, which gave a system-assigned identity before,
fails the plan: remove the line (unset now means SystemAssigned) or write
`identity = { type = "SystemAssigned" }`. `identity_ids` is a list of strings, as in the other
Libre DevOps modules.

5.1.0 also checks at plan time what the provider or Azure refused at apply: `identity.type` must be
`None`, `SystemAssigned`, `UserAssigned` or `"SystemAssigned, UserAssigned"`; `identity_ids` is
required for a `UserAssigned` type and not allowed for the others; and
`delivery_identity_role_assignments` need a source with a system-assigned identity, since the
module grants the roles to it.

## Upgrading from 4.x

Version 5 of this module requires azurerm `>= 5.0.0, < 6.0.0`. azurerm 5 renamed the id endpoints
of both event subscription resources and an attribute of the system topic, and the module follows:

| 4.x | 5.x |
|-----|-----|
| `event_subscriptions[*].eventhub_endpoint_id` | `event_subscriptions[*].eventhub_id` |
| `event_subscriptions[*].service_bus_queue_endpoint_id` | `event_subscriptions[*].service_bus_queue_id` |
| `event_subscriptions[*].service_bus_topic_endpoint_id` | `event_subscriptions[*].service_bus_topic_id` |
| `event_subscriptions[*].hybrid_connection_endpoint_id` | `event_subscriptions[*].hybrid_connection_id` |
| output `system_topic_metric_arm_resource_ids` | output `system_topic_metric_resource_ids` |

Terraform would normally drop an object key the type does not declare without an error, so the
module still declares the four old keys, only to fail the plan with a message naming the new ones
when any is set. The old output name still works, as an alias of the new one, until 6.0.0: move
to `system_topic_metric_resource_ids` before then.

azurerm 5 also checks `azure_function_endpoint.function_id` as a Function's own resource id
(`<function app id>/functions/<name>`), case-sensitively, where 4.x took any resource id. The
module checks the same shape, so a 4.x value such as a function app id, or one with
`resourcegroups` in lower case, fails the plan with a message saying what is expected.

azurerm 5 registers no resource providers by default. The subscription needs `Microsoft.EventGrid`
registered, plus the providers of whatever the subscriptions deliver to; list them in the
provider's `resource_providers_to_register`, as the examples do.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `access_keys_off` | `azurerm_eventgrid_topic` | Set `local_auth_enabled` to false, so that the topic's access keys stop working and publishers sign in with Microsoft Entra ID. |
| `access_keys_off` | `azurerm_eventgrid_domain` | Set `local_auth_enabled` to false, so that the domain's access keys stop working and publishers sign in with Microsoft Entra ID. |
| `event_grid_old_tls_refused` | `azapi_update_resource` | Set `minimumTlsVersionAllowed` to 1.2 or later (`minimum_tls_version` in the Libre DevOps module), so that publishers cannot connect with TLS 1.0 or 1.1. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Security scan exceptions

| Id | Where | Justification |
|:--|:--|:--|
| AVD-AZU-0013 | `examples/complete` vault | The Consumption rotor writes rotated secrets from Logic Apps' shared outbound IPs, which must not be allow-listed per the Logic App standard, so the public-tier example vault is network-open and RBAC-gated. The private example demonstrates the deny-by-default vault posture. |
