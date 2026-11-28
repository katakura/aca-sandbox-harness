using 'playground-rbac.bicep'

param location = 'japaneast'
param playgroundRgName = 'rg-blog-verify-playground'

// Filled from main.bicep output uamiPrincipalId
param uamiPrincipalId = '564cf058-72d8-42eb-affe-619f717df8de'
