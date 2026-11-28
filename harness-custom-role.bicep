// Deploy at SUBSCRIPTION scope. Defines a custom role scoped to exactly what
// the day-to-day harness needs: create/list/delete/exec/shell/stop/resume on
// sandboxes. It deliberately EXCLUDES egress policy writes and secrets
// read/write/peek, so the harness can never loosen its own network sandbox
// or read out injected credentials, even though it operates sandboxes freely.
//
// Assign this role (instead of the built-in "Container Apps SandboxGroup Data
// Owner") to the harness SP, scoped to the one sandbox group, to replace
// harnessDataOwner in harness-sp-rbac.bicep.

targetScope = 'subscription'

@description('Display name for the custom role.')
param roleName string = 'ACA Sandbox Harness Operator'

resource harnessOperatorRole 'Microsoft.Authorization/roleDefinitions@2022-04-01' = {
  name: guid(subscription().id, roleName)
  properties: {
    roleName: roleName
    description: 'Day-to-day sandbox operations only: create/list/delete/exec/shell/stop/resume. Excludes egress policy and secrets (read/write/peek) so the harness cannot loosen its own network sandbox or read out injected credentials.'
    type: 'CustomRole'
    assignableScopes: [
      subscription().id
    ]
    permissions: [
      {
        actions: []
        notActions: []
        dataActions: [
          'Microsoft.App/sandboxGroups/sandboxes/read'
          'Microsoft.App/sandboxGroups/sandboxes/write'
          'Microsoft.App/sandboxGroups/sandboxes/delete'
          'Microsoft.App/sandboxGroups/sandboxes/executeCommand/action'
          'Microsoft.App/sandboxGroups/sandboxes/executeShellCommand/action'
          'Microsoft.App/sandboxGroups/sandboxes/exec/stream/action'
          'Microsoft.App/sandboxGroups/sandboxes/stop/action'
          'Microsoft.App/sandboxGroups/sandboxes/resume/action'
          'Microsoft.App/sandboxGroups/sandboxes/logstream/action'
        ]
        notDataActions: []
      }
    ]
  }
}

output roleDefinitionId string = harnessOperatorRole.id
