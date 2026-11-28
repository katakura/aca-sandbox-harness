using 'harness-sp-rbac.bicep'

param sandboxGroupName = 'sbg-blog-verify'

// sp-aca-sandbox-harness の SP オブジェクトID(az ad sp show --id <appId> --query id -o tsv)
param harnessSpPrincipalId = '<HARNESS_SP_OBJECT_ID>'

// harness-custom-role.bicep の出力(roleDefinitionId)
param harnessOperatorRoleDefinitionId = '/subscriptions/<YOUR_SUBSCRIPTION_ID>/providers/Microsoft.Authorization/roleDefinitions/<ROLE_DEFINITION_ID>'
