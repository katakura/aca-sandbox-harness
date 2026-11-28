// Deploy at SUBSCRIPTION scope: az deployment sub create --location <region> --template-file playground-rbac.bicep --parameters playground-rbac.bicepparam
// Purpose: scope the sandbox's managed identity to exactly one resource group —
// the "playground" RG where az/terraform/helm verification work for blog articles
// actually creates and destroys real Azure resources. The sandbox's UAMI gets
// Contributor ONLY here, never on the subscription itself. If the sandbox is ever
// compromised, the blast radius is this one resource group.

targetScope = 'subscription'

@description('Region for the playground resource group.')
param location string = 'japaneast'

@description('Name of the resource group where blog-article verification resources are created/destroyed.')
param playgroundRgName string = 'rg-blog-verify-playground'

@description('principalId (object ID) of the sandbox user-assigned managed identity. Output of main.bicep as uamiPrincipalId.')
param uamiPrincipalId string

resource playgroundRg 'Microsoft.Resources/resourceGroups@2024-11-01' = {
  name: playgroundRgName
  location: location
}

module rbac 'modules/rg-contributor.bicep' = {
  name: 'uami-contributor-on-playground-rg'
  scope: playgroundRg
  params: {
    principalId: uamiPrincipalId
    principalType: 'ServicePrincipal'
  }
}

output playgroundRgId string = playgroundRg.id
