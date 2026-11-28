using 'main.bicep'

param location = 'japaneast'
param sandboxGroupName = 'sbg-blog-verify'
param uamiName = 'id-blog-sandbox'

// Fill in with: az ad signed-in-user show --query id -o tsv
param principalId = '<YOUR_OBJECT_ID>'

param maxSandboxCount = 5
param defaultTimeoutSeconds = 7200
