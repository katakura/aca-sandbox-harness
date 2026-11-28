@description('Region for all resources. Verify Sandboxes is available in this region before deploying.')
param location string = 'japaneast'

@description('Name of the sandbox group that hosts this personal verification environment.')
param sandboxGroupName string = 'sbg-blog-verify'

@description('Name of the user-assigned managed identity used for credential injection (Azure calls from inside the sandbox go through this identity, never a raw secret).')
param uamiName string = 'id-blog-sandbox'

@description('Object ID of the user who will call the sandbox data-plane APIs (you). Get it with: az ad signed-in-user show --query id -o tsv')
param principalId string

@description('Max number of sandboxes allowed concurrently in this group. Kept low for a personal/hobby workload.')
param maxSandboxCount int = 5

@description('Default sandbox timeout in seconds before Azure auto-stops an idle sandbox.')
param defaultTimeoutSeconds int = 7200

resource uami 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: uamiName
  location: location
}

resource sandboxGroup 'Microsoft.App/sandboxGroups@2026-02-01-preview' = {
  name: sandboxGroupName
  location: location
  tags: {
    purpose: 'blog-verification'
    owner: 'personal'
  }
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${uami.id}': {}
    }
  }
  properties: {
    defaultCpu: '1'
    defaultMemory: '2Gi'
    defaultDisk: '20Gi'
    maxSandboxCount: maxSandboxCount
    defaultTimeoutSeconds: defaultTimeoutSeconds
  }
}

// "Container Apps SandboxGroup Data Owner" role, scoped to this one sandbox group only.
// Without this role assignment the `aca` CLI / SDK cannot manage sandboxes inside the group.
var dataOwnerRoleId = 'c24cf47c-5077-412d-a19c-45202126392c'

resource dataOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(sandboxGroup.id, principalId, dataOwnerRoleId)
  scope: sandboxGroup
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', dataOwnerRoleId)
    principalId: principalId
    principalType: 'User'
  }
}

output sandboxGroupId string = sandboxGroup.id
output uamiPrincipalId string = uami.properties.principalId
output uamiClientId string = uami.properties.clientId
