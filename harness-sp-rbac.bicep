// Deploy at resource-group scope (same RG as main.bicep: rg-blog-sandbox-host).
// Grants the harness's dedicated Service Principal a CUSTOM role (see
// harness-custom-role.bicep) scoped to this one sandbox group only — NOT the
// built-in "Container Apps SandboxGroup Data Owner", which (confirmed by
// testing) also permits egress-policy and secrets writes. The custom role
// deliberately excludes those, so the harness can run sandboxes day-to-day but
// can never loosen its own network sandbox or read out injected credentials.

@description('Existing sandbox group name (from main.bicep).')
param sandboxGroupName string = 'sbg-blog-verify'

@description('Object (principal) ID of the harness Service Principal.')
param harnessSpPrincipalId string

@description('Full resource ID of the custom role (output of harness-custom-role.bicep).')
param harnessOperatorRoleDefinitionId string

resource sandboxGroup 'Microsoft.App/sandboxGroups@2026-02-01-preview' existing = {
  name: sandboxGroupName
}

resource harnessOperator 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(sandboxGroup.id, harnessSpPrincipalId, harnessOperatorRoleDefinitionId)
  scope: sandboxGroup
  properties: {
    roleDefinitionId: harnessOperatorRoleDefinitionId
    principalId: harnessSpPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// Data Owner only grants DataActions (sandbox operations), not the plain ARM
// "read" action on the sandboxGroup resource itself. `aca doctor`/`aca` need
// that ARM-level read to confirm the group exists, so add read-only Reader
// scoped to this one resource (never write/delete — those stay DataActions only).
var readerRoleId = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'

resource harnessReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(sandboxGroup.id, harnessSpPrincipalId, readerRoleId)
  scope: sandboxGroup
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', readerRoleId)
    principalId: harnessSpPrincipalId
    principalType: 'ServicePrincipal'
  }
}
