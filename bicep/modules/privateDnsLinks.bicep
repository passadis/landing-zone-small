// Links every private DNS zone (in the hub) to every VNet, so all VMs resolve
// <name>.vault.azure.net / <name>.blob.core.windows.net to private endpoint IPs.

param zoneNames string[]
param vnets { name: string, id: string }[]
param tags object

var links = flatten(map(zoneNames, zoneName => map(vnets, vnet => {
  zoneName: zoneName
  vnetName: vnet.name
  vnetId: vnet.id
})))

resource link 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [
  for l in links: {
    name: '${l.zoneName}/link-${l.vnetName}'
    location: 'global'
    tags: tags
    properties: {
      registrationEnabled: false
      virtualNetwork: {
        id: l.vnetId
      }
    }
  }
]
