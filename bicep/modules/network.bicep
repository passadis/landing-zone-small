// VNet with a workload subnet (VM, protected by an NSG) and a private-endpoint subnet.
import { nsgRule } from 'types.bicep'

param vnetName string
param nsgName string
param location string
param tags object
param addressSpace string
param workloadSubnetPrefix string
param endpointSubnetPrefix string
param nsgRules nsgRule[]

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: nsgName
  location: location
  tags: tags
  properties: {
    securityRules: [
      for rule in nsgRules: {
        name: rule.name
        properties: {
          priority: rule.priority
          direction: 'Inbound'
          access: rule.access
          protocol: rule.protocol
          sourceAddressPrefix: rule.source
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: rule.port
        }
      }
    ]
  }
}

// Subnets are declared inline so that redeployments never remove them.
// defaultOutboundAccess: false = private subnets, no implicit internet egress.
resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [addressSpace]
    }
    subnets: [
      {
        name: 'snet-workload'
        properties: {
          addressPrefix: workloadSubnetPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
      {
        name: 'snet-private-endpoints'
        properties: {
          addressPrefix: endpointSubnetPrefix
          defaultOutboundAccess: false
        }
      }
    ]
  }
}

output vnetId string = vnet.id
output vnetName string = vnet.name
output workloadSubnetId string = vnet.properties.subnets[0].id
output endpointSubnetId string = vnet.properties.subnets[1].id
