// Agent Controls through the direct API (Unified Moderate):
//   * a Content Safety resource that stores the policy and evaluates requests
//   * an AI Services resource with one model deployment, used by the LLM judges
// No Foundry project or agent.

@description('Prefix for resource names. Used as custom subdomains, so it must be globally unique.')
param namePrefix string

@description('Region. Tested in australiaeast and eastus2.')
param location string = resourceGroup().location

@description('Model used by the LLM judges.')
param modelName string = 'gpt-4.1-mini'

@description('Model version. Check what is available: az cognitiveservices model list -l <region>')
param modelVersion string = '2025-04-14'

@description('Deployment capacity, in thousands of tokens per minute.')
param modelCapacity int = 50

@description('Object ID of the person running the demo (az ad signed-in-user show --query id -o tsv).')
param userObjectId string

// Agent Controls lives on a Content Safety resource. It stores the policy (raiPolicies,
// raiRegos) and serves the Unified Moderate API.
resource contentSafety 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: '${namePrefix}-cs'
  location: location
  kind: 'ContentSafety'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' } // used to call the judge model
  properties: {
    customSubDomainName: '${namePrefix}-cs' // required for Entra ID auth
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: true // Entra ID only, no API keys
  }
}

// Hosts the model the LLM judges call.
resource models 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: '${namePrefix}-models'
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  properties: {
    customSubDomainName: '${namePrefix}-models'
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: true
  }
}

resource model 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: models
  name: modelName
  sku: { name: 'GlobalStandard', capacity: modelCapacity }
  properties: {
    model: { format: 'OpenAI', name: modelName, version: modelVersion }
  }
}

// ---------- Role assignments ----------
var roles = {
  cognitiveServicesUser: 'a97b65f3-24c7-4388-baec-2e87135dc908' // call Unified Moderate
  openAiUser: '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd' // LLM judge inference
}

// You: call the API.
resource userCanCall 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(contentSafety.id, userObjectId, roles.cognitiveServicesUser)
  scope: contentSafety
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.cognitiveServicesUser)
    principalId: userObjectId
    principalType: 'User'
  }
}

// The Content Safety resource: call the judge model with its OWN identity, not yours.
resource judgeAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(models.id, contentSafety.id, roles.openAiUser)
  scope: models
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.openAiUser)
    principalId: contentSafety.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

output contentSafetyAccountId string = contentSafety.id
output agentControlsEndpoint string = 'https://${namePrefix}-cs.cognitiveservices.azure.com'
output judgeEndpoint string = 'https://${namePrefix}-models.openai.azure.com/'
output modelDeployment string = model.name
