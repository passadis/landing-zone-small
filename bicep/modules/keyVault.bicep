// RBAC-enabled Key Vault, its secrets and a private endpoint.

param name string
param location string
param tags object
param endpointSubnetId string
param privateDnsZoneId string

@description('Names of the secrets to create (plain list, so what-if can show them).')
param secretNames string[] = []

@secure()
@description('Secret values: { name: value }.')
param secrets object = {}

resource keyVault 'Microsoft.KeyVault/vaults@2024-11-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    tenantId: tenant().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    // Bicep writes secrets through Azure Resource Manager (control plane), so the deployer
    // needs no data-plane role. Public access stays on so you can browse secrets in the portal.
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      defaultAction: 'Allow'
      bypass: 'AzureServices'
    }
  }
}

resource secret 'Microsoft.KeyVault/vaults/secrets@2024-11-01' = [
  for secretName in secretNames: {
    parent: keyVault
    name: secretName
    properties: {
      value: secrets[secretName]
    }
  }
]

module privateEndpoint 'privateEndpoint.bicep' = {
  name: 'pe-${name}'
  params: {
    name: 'pe-${name}'
    location: location
    tags: tags
    subnetId: endpointSubnetId
    targetResourceId: keyVault.id
    groupId: 'vault'
    privateDnsZoneId: privateDnsZoneId
  }
}

output id string = keyVault.id
output name string = keyVault.name
