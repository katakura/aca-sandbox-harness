// Module deployed at resource-group scope: grants Contributor on THIS resource group
// to the given principal. Called from playground-rbac.bicep via a scoped module.

@description('principalId (object ID) of the identity to grant Contributor to.')
param principalId string

@description('Principal type, e.g. ServicePrincipal for a managed identity.')
param principalType string = 'ServicePrincipal'

var contributorRoleId = 'b24988ac-6180-42a0-ab88-20f7382dd24c'

resource contributorAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, principalId, contributorRoleId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributorRoleId)
    principalId: principalId
    principalType: principalType
  }
}
