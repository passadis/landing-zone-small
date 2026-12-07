// Shared user-defined types (imported by main.bicep and the modules).

@export()
@description('Inbound NSG rule for a workload subnet.')
type nsgRule = {
  name: string
  priority: int
  access: 'Allow' | 'Deny'
  protocol: 'Tcp' | 'Udp' | '*'
  source: string
  port: string
}

@export()
@description('Resource names of one zone, produced by the naming convention in main.bicep.')
type zoneNames = {
  resourceGroup: string
  vnet: string
  nsg: string
  vm: string
  keyVault: string
  storageAccount: string
}

@export()
@description('Private DNS zones (hosted in the hub) used by the private endpoints.')
type privateDnsZoneIds = {
  keyVault: string
  blob: string
}
