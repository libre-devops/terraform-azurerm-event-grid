# Plan-time tests for the module. The provider is mocked, so no credentials, no features block,
# and no cloud calls are needed:
#   terraform init -backend=false && terraform test

mock_provider "azurerm" {}
mock_provider "azapi" {}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01"
  location          = "uksouth"
  tags              = { Environment = "tst" }

  topics = {
    "evgt-ldo-uks-tst-01" = {
      inbound_ip_rules = [{ ip_mask = "203.0.113.0/24" }]
    }
  }

  system_topics = {
    "egst-ldo-uks-tst-01" = {
      source_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.KeyVault/vaults/kv-ldo-uks-tst-01"
      topic_type         = "Microsoft.KeyVault.vaults"
    }
  }

  domains = {
    "evgd-ldo-uks-tst-01" = {
      domain_topics = ["evgdt-orders", "evgdt-billing"]
    }
  }

  event_subscriptions = {
    "evgs-secret-rotation" = {
      system_topic         = "egst-ldo-uks-tst-01"
      included_event_types = ["Microsoft.KeyVault.SecretNearExpiry", "Microsoft.KeyVault.SecretExpired"]

      webhook_endpoint = {
        url = "https://example.com/api/rotate?code=x"
      }

      retry_policy = {
        max_delivery_attempts = 10
        event_time_to_live    = 1440
      }

      storage_blob_dead_letter_destination = {
        storage_account_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Storage/storageAccounts/saldoukststdeadletter"
        storage_blob_container_name = "deadletter"
      }

      delivery_identity_role_assignments = [
        { scope = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Storage/storageAccounts/saldoukststdeadletter", role_definition_name = "Storage Queue Data Message Sender" }
      ]
    }

    "evgs-topic-fanout" = {
      topic = "evgt-ldo-uks-tst-01"

      service_bus_queue_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.ServiceBus/namespaces/sb-ldo-uks-tst-01/queues/sbq-events"

      delivery_identity = {}

      advanced_filter = {
        string_in           = [{ key = "data.severity", values = ["High", "Critical"] }]
        number_greater_than = [{ key = "data.count", value = 5 }]
      }

      storage_blob_dead_letter_destination = {
        storage_account_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Storage/storageAccounts/saldoukststdeadletter"
        storage_blob_container_name = "deadletter"
      }
    }

    "evgs-rg-audit" = {
      scope = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01"

      storage_queue_endpoint = {
        storage_account_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Storage/storageAccounts/saldoukststdeadletter"
        queue_name         = "audit"
      }

      subject_filter = {
        subject_begins_with = "/subscriptions/"
      }

      storage_blob_dead_letter_destination = {
        storage_account_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Storage/storageAccounts/saldoukststdeadletter"
        storage_blob_container_name = "deadletter"
      }
    }
  }
}

# Defaults: Entra-only topics (local auth off), EventGridSchema both ways, public network on.
run "sensible_defaults" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].local_auth_enabled == false
    error_message = "Custom topics should default to local auth off: Entra ID is the posture."
  }

  assert {
    condition     = azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].input_schema == "EventGridSchema"
    error_message = "Topics should default to the EventGridSchema input schema."
  }

  assert {
    condition     = azapi_update_resource.topic_tls["evgt-ldo-uks-tst-01"].body.properties.minimumTlsVersionAllowed == "1.2"
    error_message = "The TLS shim should default topics to 1.2: the service itself defaults to 1.0 and azurerm before 5.10.0 cannot set it."
  }

  assert {
    condition     = azurerm_eventgrid_system_topic.this["egst-ldo-uks-tst-01"].topic_type == "Microsoft.KeyVault.vaults"
    error_message = "System topics should carry their source topic type."
  }

  assert {
    condition     = azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].resource_group_name == "rg-ldo-uks-tst-01"
    error_message = "The resource group name should be parsed from resource_group_id."
  }
}

# Source routing: system topic subscriptions use the dedicated resource, module topics and raw
# scopes use the generic resource with the right scope.
run "subscription_sources_route" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_system_topic_event_subscription.this["evgs-secret-rotation"].system_topic == "egst-ldo-uks-tst-01"
    error_message = "System topic subscriptions should route to the dedicated resource."
  }

  assert {
    condition     = length([for k, v in azurerm_eventgrid_event_subscription.this : k]) == 2
    error_message = "Topic and scope subscriptions should route to the generic resource."
  }

  assert {
    condition     = azurerm_eventgrid_event_subscription.this["evgs-rg-audit"].scope == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01"
    error_message = "Raw scope subscriptions should pass their scope through."
  }

  assert {
    condition     = contains(azurerm_eventgrid_system_topic_event_subscription.this["evgs-secret-rotation"].included_event_types, "Microsoft.KeyVault.SecretNearExpiry")
    error_message = "Included event types should pass through."
  }
}

# Rendering: filters, retry, dead letter, delivery identity, domain topics.
run "nested_blocks_render" {
  command = plan

  assert {
    condition     = tolist(azurerm_eventgrid_event_subscription.this["evgs-topic-fanout"].advanced_filter)[0].string_in[0].values[0] == "High"
    error_message = "Advanced string_in filters should render."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_event_subscription.this["evgs-topic-fanout"].advanced_filter)[0].number_greater_than[0].value == 5
    error_message = "Advanced number filters should render."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_event_subscription.this["evgs-topic-fanout"].delivery_identity)[0].type == "SystemAssigned"
    error_message = "delivery_identity = {} should default to the system-assigned identity."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_system_topic_event_subscription.this["evgs-secret-rotation"].retry_policy)[0].max_delivery_attempts == 10
    error_message = "Explicit retry policies should render."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_system_topic_event_subscription.this["evgs-secret-rotation"].storage_blob_dead_letter_destination)[0].storage_blob_container_name == "deadletter"
    error_message = "Dead letter destinations should render."
  }

  assert {
    condition     = azurerm_eventgrid_domain_topic.this["evgd-ldo-uks-tst-01/evgdt-orders"].name == "evgdt-orders"
    error_message = "Domain topics should flatten onto domain/topic composite keys."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_event_subscription.this["evgs-rg-audit"].subject_filter)[0].subject_begins_with == "/subscriptions/"
    error_message = "Subject filters should render."
  }
}

# Validation: a subscription with two sources is rejected.
run "two_sources_are_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-broken" = {
        topic        = "evgt-ldo-uks-tst-01"
        system_topic = "egst-ldo-uks-tst-01"

        webhook_endpoint = { url = "https://example.com/hook" }
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Validation: a subscription with two endpoints is rejected.
run "two_endpoints_are_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-broken" = {
        topic = "evgt-ldo-uks-tst-01"

        webhook_endpoint = { url = "https://example.com/hook" }
        eventhub_id      = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.EventHub/namespaces/evhns-ldo-uks-tst-01/eventhubs/evh-ldo-uks-tst-01"
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Validation: a topic reference that names no key in var.topics is rejected.
run "unknown_topic_reference_is_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-broken" = {
        topic = "evgt-does-not-exist"

        webhook_endpoint = { url = "https://example.com/hook" }
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Validation: Dynamic delivery properties need a source_field.
run "dynamic_delivery_property_without_source_is_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-broken" = {
        topic = "evgt-ldo-uks-tst-01"

        webhook_endpoint = { url = "https://example.com/hook" }

        delivery_properties = [
          { header_name = "x-correlation", type = "Dynamic" }
        ]
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Validation: input mappings only make sense on CustomEventSchema topics.
run "input_mapping_on_eventgridschema_is_rejected" {
  command = plan

  variables {
    topics = {
      "evgt-broken" = {
        input_mapping_fields = { subject = "payload.subject" }
      }
    }
  }

  expect_failures = [var.topics]
}

# Rendering: the module creates delivery role assignments keyed by subscription/index.
run "delivery_role_assignments_render" {
  command = plan

  assert {
    condition     = azurerm_role_assignment.delivery["evgs-secret-rotation/0"].role_definition_name == "Storage Queue Data Message Sender"
    error_message = "Delivery role assignments should flatten onto subscription/index composite keys."
  }
}

# Validation: delivery role assignments need a module-managed source with an identity.
run "delivery_role_assignments_without_identity_are_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-broken" = {
        scope = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01"

        webhook_endpoint = { url = "https://example.com/hook" }

        delivery_identity_role_assignments = [
          { scope = "/subscriptions/00000000-0000-0000-0000-000000000000", role_definition_name = "Reader" }
        ]
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Validation: the TLS floor takes only real TLS versions.
run "bad_tls_version_is_rejected" {
  command = plan

  variables {
    topics = {
      "evgt-broken" = {
        minimum_tls_version = "1.3"
      }
    }
  }

  expect_failures = [var.topics]
}

# azurerm 5 renamed the id endpoints (eventhub_id, service_bus_queue_id, service_bus_topic_id,
# hybrid_connection_id) and the system topic's metric_resource_id: the new names reach both
# subscription resources and the renamed output.
run "azurerm_5_endpoint_names_render" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-to-hub" = {
        system_topic = "egst-ldo-uks-tst-01"
        eventhub_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.EventHub/namespaces/evhns-ldo-uks-tst-01/eventhubs/evh-ldo-uks-tst-01"
      }

      "evgs-to-sb-topic" = {
        topic                = "evgt-ldo-uks-tst-01"
        service_bus_topic_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.ServiceBus/namespaces/sb-ldo-uks-tst-01/topics/sbt-events"
      }

      "evgs-to-relay" = {
        domain               = "evgd-ldo-uks-tst-01"
        hybrid_connection_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Relay/namespaces/relay-ldo-uks-tst-01/hybridConnections/hc-events"
      }

      "evgs-to-function" = {
        scope = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01"

        azure_function_endpoint = {
          function_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Web/sites/func-ldo-uks-tst-01/functions/OnEvent"
        }
      }
    }
  }

  assert {
    condition     = azurerm_eventgrid_system_topic_event_subscription.this["evgs-to-hub"].eventhub_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.EventHub/namespaces/evhns-ldo-uks-tst-01/eventhubs/evh-ldo-uks-tst-01"
    error_message = "eventhub_id should reach the system topic subscription."
  }

  assert {
    condition     = azurerm_eventgrid_event_subscription.this["evgs-to-sb-topic"].service_bus_topic_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.ServiceBus/namespaces/sb-ldo-uks-tst-01/topics/sbt-events"
    error_message = "service_bus_topic_id should reach the subscription."
  }

  assert {
    condition     = azurerm_eventgrid_event_subscription.this["evgs-to-relay"].hybrid_connection_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Relay/namespaces/relay-ldo-uks-tst-01/hybridConnections/hc-events"
    error_message = "hybrid_connection_id should reach the subscription."
  }

  assert {
    condition     = tolist(azurerm_eventgrid_event_subscription.this["evgs-to-function"].azure_function_endpoint)[0].function_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Web/sites/func-ldo-uks-tst-01/functions/OnEvent"
    error_message = "A Function resource id should pass the function_id check and reach the subscription."
  }

  assert {
    condition     = contains(keys(output.system_topic_metric_resource_ids), "egst-ldo-uks-tst-01")
    error_message = "system_topic_metric_resource_ids should map each system topic."
  }

  assert {
    condition     = keys(output.system_topic_metric_arm_resource_ids) == keys(output.system_topic_metric_resource_ids)
    error_message = "The deprecated 4.x output name should still map the same system topics."
  }

  # These subscriptions set no dead-letter destination, which the advisory check points out.
  expect_failures = [check.subscriptions_have_dead_letter]
}

run "service_bus_queue_id_renders" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_event_subscription.this["evgs-topic-fanout"].service_bus_queue_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.ServiceBus/namespaces/sb-ldo-uks-tst-01/queues/sbq-events"
    error_message = "service_bus_queue_id should reach the subscription."
  }
}

# A 4.x *_endpoint_id key fails the plan with the new name, rather than being dropped.
run "the_4x_endpoint_id_keys_are_rejected" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-4x" = {
        topic                = "evgt-ldo-uks-tst-01"
        eventhub_endpoint_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.EventHub/namespaces/evhns-ldo-uks-tst-01/eventhubs/evh-ldo-uks-tst-01"
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# azurerm 5 takes only a Function's own resource id for function_id: a function app id, which
# 4.x accepted, fails the plan.
run "a_function_app_id_is_rejected_as_function_id" {
  command = plan

  variables {
    event_subscriptions = {
      "evgs-4x-function" = {
        topic = "evgt-ldo-uks-tst-01"

        azure_function_endpoint = {
          function_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.Web/sites/func-ldo-uks-tst-01"
        }
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}

# Topics, system topics and domains get a system-assigned identity unless the caller says otherwise.
run "identity_defaults_to_system_assigned" {
  command = plan

  assert {
    condition     = one(azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].identity).type == "SystemAssigned"
    error_message = "A topic without identity should get a system-assigned identity."
  }

  assert {
    condition     = one(azurerm_eventgrid_system_topic.this["egst-ldo-uks-tst-01"].identity).type == "SystemAssigned"
    error_message = "A system topic without identity should get a system-assigned identity."
  }

  assert {
    condition     = one(azurerm_eventgrid_domain.this["evgd-ldo-uks-tst-01"].identity).type == "SystemAssigned"
    error_message = "A domain without identity should get a system-assigned identity."
  }
}

run "identity_none_omits_the_identity_block" {
  command = plan

  variables {
    topics = {
      "evgt-ldo-uks-tst-01" = { identity = { type = "None" } }
    }

    system_topics = {
      "egst-ldo-uks-tst-01" = {
        source_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.KeyVault/vaults/kv-ldo-uks-tst-01"
        topic_type         = "Microsoft.KeyVault.vaults"
        identity           = { type = "None" }
      }
    }

    domains = {
      "evgd-ldo-uks-tst-01" = { identity = { type = "None" } }
    }

    # The system topic's subscription grants a delivery role to its system-assigned identity, so
    # the subscriptions go; the sources_have_subscriptions check then warns, as it should.
    event_subscriptions = {}
  }

  expect_failures = [check.sources_have_subscriptions]

  assert {
    condition = (
      length(azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].identity) == 0 &&
      length(azurerm_eventgrid_system_topic.this["egst-ldo-uks-tst-01"].identity) == 0 &&
      length(azurerm_eventgrid_domain.this["evgd-ldo-uks-tst-01"].identity) == 0
    )
    error_message = "identity = { type = \"None\" } should omit the identity block."
  }
}

run "user_assigned_identity_passes_through" {
  command = plan

  variables {
    topics = {
      "evgt-ldo-uks-tst-01" = {
        identity = { type = "UserAssigned", identity_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-ldo-uks-tst-01"] }
      }
    }
  }

  assert {
    condition     = one(azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].identity).type == "UserAssigned" && length(one(azurerm_eventgrid_topic.this["evgt-ldo-uks-tst-01"].identity).identity_ids) == 1
    error_message = "A caller's UserAssigned identity should reach the topic unchanged."
  }
}

run "rejects_user_assigned_identity_without_identity_ids" {
  command = plan

  variables {
    topics = {
      "evgt-ldo-uks-tst-01" = { identity = { type = "UserAssigned" } }
    }

    system_topics = {
      "egst-ldo-uks-tst-01" = {
        source_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.KeyVault/vaults/kv-ldo-uks-tst-01"
        topic_type         = "Microsoft.KeyVault.vaults"
        identity           = { type = "UserAssigned" }
      }
    }

    domains = {
      "evgd-ldo-uks-tst-01" = { identity = { type = "UserAssigned" } }
    }

    event_subscriptions = {}
  }

  expect_failures = [var.topics, var.system_topics, var.domains]
}

run "rejects_an_unknown_identity_type" {
  command = plan

  variables {
    topics = {
      "evgt-ldo-uks-tst-01" = { identity = { type = "Systemassigned" } }
    }
  }

  expect_failures = [var.topics]
}

# The module grants delivery roles to the source's system-assigned identity, so a source with
# identity None (or UserAssigned only) cannot take them.
run "delivery_role_assignments_on_a_source_without_a_system_identity_are_rejected" {
  command = plan

  variables {
    system_topics = {
      "egst-ldo-uks-tst-01" = {
        source_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-01/providers/Microsoft.KeyVault/vaults/kv-ldo-uks-tst-01"
        topic_type         = "Microsoft.KeyVault.vaults"
        identity           = { type = "None" }
      }
    }
  }

  expect_failures = [var.event_subscriptions]
}
