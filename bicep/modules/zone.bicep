// One zone = one resource group's content:
//   VNet + NSG, Key Vault, Storage account (both with private endpoints), Linux VM,
//   and the RBAC that lets the VM's managed identity use its Key Vault and Storage.
import { nsgRule, zoneNames, privateDnsZoneIds } from 'types.bicep'

@allowed(['hub', 'app', 'data'])
param zone string
param location string
param tags object
param names zoneNames

// network
param addressSpace string
param workloadSubnetPrefix string
param endpointSubnetPrefix string
param nsgRules nsgRule[]
param dnsZoneIds privateDnsZoneIds

// compute
param vmSize string
param vmPrivateIp string
param adminUsername string
param sshPublicKey string
param customData string
param publicIpDnsLabel string = ''

@description('Blob endpoint for boot diagnostics. Empty = this zone\'s own storage account.')
param bootDiagnosticsStorageUri string = ''

// key vault / storage
@description('Names of the Key Vault secrets (plain list, so what-if can show them).')
param secretNames string[] = []

@secure()
@description('Key Vault secret values: { name: value }.')
param secrets object = {}
param storageContainers string[] = []

// Built-in role definition IDs
var roles = {
  keyVaultSecretsUser: '4633458b-17de-408a-b874-0445c86b69e6'
  storageBlobDataContributor: 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
}

module network 'network.bicep' = {
  name: 'network-${zone}'
  params: {
    vnetName: names.vnet
    nsgName: names.nsg
    location: location
    tags: tags
    addressSpace: addressSpace
    workloadSubnetPrefix: workloadSubnetPrefix
    endpointSubnetPrefix: endpointSubnetPrefix
    nsgRules: nsgRules
  }
}

module keyVault 'keyVault.bicep' = {
  name: 'keyvault-${zone}'
  params: {
    name: names.keyVault
    location: location
    tags: tags
    endpointSubnetId: network.outputs.endpointSubnetId
    privateDnsZoneId: dnsZoneIds.keyVault
    secretNames: secretNames
    secrets: secrets
  }
}

module storage 'storageAccount.bicep' = {
  name: 'storage-${zone}'
  params: {
    name: names.storageAccount
    location: location
    tags: tags
    endpointSubnetId: network.outputs.endpointSubnetId
    privateDnsZoneId: dnsZoneIds.blob
    containers: storageContainers
  }
}

module vm 'linuxVm.bicep' = {
  name: 'vm-${zone}'
  params: {
    name: names.vm
    location: location
    tags: tags
    vmSize: vmSize
    adminUsername: adminUsername
    sshPublicKey: sshPublicKey
    subnetId: network.outputs.workloadSubnetId
    privateIp: vmPrivateIp
    customData: customData
    publicIpDnsLabel: publicIpDnsLabel
    bootDiagnosticsStorageUri: empty(bootDiagnosticsStorageUri) ? storage.outputs.blobEndpoint : bootDiagnosticsStorageUri
  }
}

// ------------------------------------------------------------------ RBAC for the VM identity
resource keyVaultRef 'Microsoft.KeyVault/vaults@2024-11-01' existing = {
  name: names.keyVault
}

resource storageRef 'Microsoft.Storage/storageAccounts@2024-01-01' existing = {
  name: names.storageAccount
}

resource vmKeyVaultRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(keyVaultRef.id, names.vm, roles.keyVaultSecretsUser)
  scope: keyVaultRef
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.keyVaultSecretsUser)
    principalId: vm.outputs.principalId
    principalType: 'ServicePrincipal'
  }
  dependsOn: [keyVault]
}

resource vmStorageRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storageRef.id, names.vm, roles.storageBlobDataContributor)
  scope: storageRef
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.storageBlobDataContributor)
    principalId: vm.outputs.principalId
    principalType: 'ServicePrincipal'
  }
}

output vnetId string = network.outputs.vnetId
output vnetName string = network.outputs.vnetName
output keyVaultName string = keyVault.outputs.name
output storageAccountName string = storage.outputs.name
output storageBlobEndpoint string = storage.outputs.blobEndpoint
output vmPrivateIp string = vm.outputs.privateIp
output vmPrincipalId string = vm.outputs.principalId
output publicIp string = vm.outputs.publicIp
output fqdn string = vm.outputs.fqdn
