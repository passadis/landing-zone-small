// =============================================================================
// Mini Landing Zone - Bicep
// 3 resource groups (hub, app, data). Each one: VNet, VM, Key Vault, Storage account.
// Connected as hub & spoke: VNet peering, private endpoints + hub-hosted private DNS,
// managed identities + RBAC. The hub VM (nginx) is the only public entry point.
// =============================================================================
targetScope = 'subscription'

import { nsgRule } from 'modules/types.bicep'

@description('Azure region for every resource.')
param location string = 'westeurope'

@minLength(3)
@maxLength(8)
@description('Short prefix used in every resource name (lowercase letters/digits).')
param namePrefix string = 'lzbicep'

@description('Size of the three VMs. B1s keeps the demo cheap (3 vCPUs in total).')
param vmSize string = 'Standard_B1s'

@description('Linux admin user on every VM (SSH key authentication only).')
param adminUsername string = 'azureuser'

@minLength(16)
@description('SSH public key for every VM. deploy.ps1 generates one in .ssh/.')
param sshPublicKey string

@description('Optional CIDR (for example your public IP + /32) allowed to SSH to the hub VM. Empty = no SSH from the internet.')
param adminSshSourceCidr string = ''

@description('Extra tags merged into the default tags.')
param tags object = {}

// ---------------------------------------------------------------- naming & tags
var flavor = 'Bicep'
var prefix = toLower(namePrefix)
var suffix = take(uniqueString(subscription().id, prefix, location), 5)

var commonTags = union({
  workload: 'mini-landing-zone'
  environment: 'demo'
  iac: 'bicep'
}, tags)

// <type>-<prefix>-<zone>[-<suffix>]; globally unique names get a deterministic suffix.
var names = toObject(['hub', 'app', 'data'], zone => zone, zone => {
  resourceGroup: 'rg-${prefix}-${zone}'
  vnet: 'vnet-${prefix}-${zone}'
  nsg: 'nsg-${prefix}-${zone}'
  vm: 'vm-${prefix}-${zone}'
  keyVault: 'kv-${prefix}-${zone}-${suffix}'
  storageAccount: 'st${prefix}${zone}${suffix}'
})

// ---------------------------------------------------------------- address plan
var zones = {
  hub: {
    addressSpace: '10.20.0.0/16'
    workloadSubnet: '10.20.1.0/24'
    endpointSubnet: '10.20.2.0/24'
    vmPrivateIp: '10.20.1.4'
  }
  app: {
    addressSpace: '10.21.0.0/16'
    workloadSubnet: '10.21.1.0/24'
    endpointSubnet: '10.21.2.0/24'
    vmPrivateIp: '10.21.1.4'
  }
  data: {
    addressSpace: '10.22.0.0/16'
    workloadSubnet: '10.22.1.0/24'
    endpointSubnet: '10.22.2.0/24'
    vmPrivateIp: '10.22.1.4'
  }
}

// ---------------------------------------------------------------- network security
// Hub: the only public entry point (HTTP), plus optional admin SSH.
var hubNsgRules nsgRule[] = concat(
  [
    { name: 'allow-http-from-internet', priority: 100, access: 'Allow', protocol: 'Tcp', source: 'Internet', port: '80' }
  ],
  empty(adminSshSourceCidr)
    ? []
    : [
        { name: 'allow-ssh-from-admin', priority: 110, access: 'Allow', protocol: 'Tcp', source: adminSshSourceCidr, port: '22' }
      ]
)

// Spokes: only the hub may talk to the VMs; spoke-to-spoke traffic is denied.
var spokeNsgRules nsgRule[] = [
  { name: 'allow-app-port-from-hub', priority: 100, access: 'Allow', protocol: 'Tcp', source: zones.hub.addressSpace, port: '8080' }
  { name: 'allow-ssh-from-hub', priority: 110, access: 'Allow', protocol: 'Tcp', source: zones.hub.addressSpace, port: '22' }
  { name: 'deny-other-vnet-inbound', priority: 4000, access: 'Deny', protocol: '*', source: 'VirtualNetwork', port: '*' }
]

// ---------------------------------------------------------------- cloud-init
// Templates use __TOKEN__ placeholders; renderTemplate() fills them in.
func renderTemplate(template string, tokens object) string =>
  reduce(items(tokens), template, (text, token) => replace(text, '__${token.key}__', token.value))

var workloadB64 = loadFileAsBase64('app/workload.py')

var hubCloudInit = renderTemplate(loadTextContent('cloud-init/hub.yaml'), {
  WORKLOAD_B64: workloadB64
  FLAVOR: flavor
  KEY_VAULT_NAME: names.hub.keyVault
  STORAGE_ACCOUNT: names.hub.storageAccount
  APP_IP: zones.app.vmPrivateIp
  DATA_IP: zones.data.vmPrivateIp
})

var appCloudInit = renderTemplate(loadTextContent('cloud-init/workload.yaml'), {
  WORKLOAD_B64: workloadB64
  ROLE: 'app'
  FLAVOR: flavor
  KEY_VAULT_NAME: names.app.keyVault
  STORAGE_ACCOUNT: names.app.storageAccount
  STORAGE_CONTAINER: 'content'
})

var dataCloudInit = renderTemplate(loadTextContent('cloud-init/workload.yaml'), {
  WORKLOAD_B64: workloadB64
  ROLE: 'data'
  FLAVOR: flavor
  KEY_VAULT_NAME: names.data.keyVault
  STORAGE_ACCOUNT: names.data.storageAccount
  STORAGE_CONTAINER: 'data'
})

// ---------------------------------------------------------------- Key Vault secrets per zone
var hubSecrets = {
  'platform-banner': 'Welcome to the ${flavor} mini landing zone. This banner is a secret in the hub Key Vault.'
}
var appSecrets = {
  'welcome-message': 'Hello from the app spoke! The ${flavor} deployment stored this text in Key Vault, and the VM read it with its managed identity.'
}
var dataSecrets = {
  'dataset-name': 'Landing Zone Café menu (data spoke, ${flavor})'
}

// =============================================================================
// Resource groups
// =============================================================================
resource rgHub 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: names.hub.resourceGroup
  location: location
  tags: union(commonTags, { zone: 'hub' })
}

resource rgApp 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: names.app.resourceGroup
  location: location
  tags: union(commonTags, { zone: 'app' })
}

resource rgData 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: names.data.resourceGroup
  location: location
  tags: union(commonTags, { zone: 'data' })
}

// =============================================================================
// Shared platform service: private DNS zones live in the hub
// =============================================================================
module dnsZones 'modules/privateDnsZones.bicep' = {
  scope: rgHub
  name: 'lz-dns-zones'
  params: {
    tags: commonTags
  }
}

// =============================================================================
// Zones: each one = VNet + NSG + Key Vault + Storage + VM (+ private endpoints, RBAC)
// =============================================================================
module hub 'modules/zone.bicep' = {
  scope: rgHub
  name: 'lz-zone-hub'
  params: {
    zone: 'hub'
    location: location
    tags: rgHub.tags
    names: names.hub
    addressSpace: zones.hub.addressSpace
    workloadSubnetPrefix: zones.hub.workloadSubnet
    endpointSubnetPrefix: zones.hub.endpointSubnet
    nsgRules: hubNsgRules
    dnsZoneIds: dnsZones.outputs.zoneIds
    vmSize: vmSize
    vmPrivateIp: zones.hub.vmPrivateIp
    adminUsername: adminUsername
    sshPublicKey: sshPublicKey
    customData: hubCloudInit
    publicIpDnsLabel: '${prefix}-${suffix}'
    secretNames: objectKeys(hubSecrets)
    secrets: hubSecrets
  }
}

module app 'modules/zone.bicep' = {
  scope: rgApp
  name: 'lz-zone-app'
  params: {
    zone: 'app'
    location: location
    tags: rgApp.tags
    names: names.app
    addressSpace: zones.app.addressSpace
    workloadSubnetPrefix: zones.app.workloadSubnet
    endpointSubnetPrefix: zones.app.endpointSubnet
    nsgRules: spokeNsgRules
    dnsZoneIds: dnsZones.outputs.zoneIds
    vmSize: vmSize
    vmPrivateIp: zones.app.vmPrivateIp
    adminUsername: adminUsername
    sshPublicKey: sshPublicKey
    customData: appCloudInit
    bootDiagnosticsStorageUri: hub.outputs.storageBlobEndpoint // platform storage collects every VM's boot logs
    storageContainers: ['content']
    secretNames: objectKeys(appSecrets)
    secrets: appSecrets
  }
}

module data 'modules/zone.bicep' = {
  scope: rgData
  name: 'lz-zone-data'
  params: {
    zone: 'data'
    location: location
    tags: rgData.tags
    names: names.data
    addressSpace: zones.data.addressSpace
    workloadSubnetPrefix: zones.data.workloadSubnet
    endpointSubnetPrefix: zones.data.endpointSubnet
    nsgRules: spokeNsgRules
    dnsZoneIds: dnsZones.outputs.zoneIds
    vmSize: vmSize
    vmPrivateIp: zones.data.vmPrivateIp
    adminUsername: adminUsername
    sshPublicKey: sshPublicKey
    customData: dataCloudInit
    bootDiagnosticsStorageUri: hub.outputs.storageBlobEndpoint
    storageContainers: ['data']
    secretNames: objectKeys(dataSecrets)
    secrets: dataSecrets
  }
}

// =============================================================================
// Connectivity: hub <-> spoke VNet peering (no spoke-to-spoke peering)
// =============================================================================
module peerHubToApp 'modules/vnetPeering.bicep' = {
  scope: rgHub
  name: 'lz-peer-hub-to-app'
  params: {
    localVnetName: hub.outputs.vnetName
    remoteVnetId: app.outputs.vnetId
    peeringName: 'peer-hub-to-app'
  }
}

module peerAppToHub 'modules/vnetPeering.bicep' = {
  scope: rgApp
  name: 'lz-peer-app-to-hub'
  params: {
    localVnetName: app.outputs.vnetName
    remoteVnetId: hub.outputs.vnetId
    peeringName: 'peer-app-to-hub'
  }
}

module peerHubToData 'modules/vnetPeering.bicep' = {
  scope: rgHub
  name: 'lz-peer-hub-to-data'
  params: {
    localVnetName: hub.outputs.vnetName
    remoteVnetId: data.outputs.vnetId
    peeringName: 'peer-hub-to-data'
  }
  dependsOn: [peerHubToApp] // the hub VNet accepts one peering change at a time
}

module peerDataToHub 'modules/vnetPeering.bicep' = {
  scope: rgData
  name: 'lz-peer-data-to-hub'
  params: {
    localVnetName: data.outputs.vnetName
    remoteVnetId: hub.outputs.vnetId
    peeringName: 'peer-data-to-hub'
  }
}

// Every VNet resolves privatelink.* names through the hub's private DNS zones.
module dnsLinks 'modules/privateDnsLinks.bicep' = {
  scope: rgHub
  name: 'lz-dns-links'
  params: {
    zoneNames: dnsZones.outputs.zoneNames
    vnets: [
      { name: hub.outputs.vnetName, id: hub.outputs.vnetId }
      { name: app.outputs.vnetName, id: app.outputs.vnetId }
      { name: data.outputs.vnetName, id: data.outputs.vnetId }
    ]
    tags: commonTags
  }
}

// =============================================================================
// Outputs
// =============================================================================
output demoUrl string = 'http://${hub.outputs.fqdn}'
output hubPublicIp string = hub.outputs.publicIp
output resourceGroups object = {
  hub: rgHub.name
  app: rgApp.name
  data: rgData.name
}
output keyVaults object = {
  hub: hub.outputs.keyVaultName
  app: app.outputs.keyVaultName
  data: data.outputs.keyVaultName
}
output storageAccounts object = {
  hub: hub.outputs.storageAccountName
  app: app.outputs.storageAccountName
  data: data.outputs.storageAccountName
}
output vmPrivateIps object = {
  hub: hub.outputs.vmPrivateIp
  app: app.outputs.vmPrivateIp
  data: data.outputs.vmPrivateIp
}
output sshCommands object = {
  hub: 'ssh -i .ssh/lz_bicep ${adminUsername}@${hub.outputs.fqdn}'
  app: 'ssh -i .ssh/lz_bicep -o ProxyCommand="ssh -i .ssh/lz_bicep -W %h:%p ${adminUsername}@${hub.outputs.fqdn}" ${adminUsername}@${app.outputs.vmPrivateIp}'
  data: 'ssh -i .ssh/lz_bicep -o ProxyCommand="ssh -i .ssh/lz_bicep -W %h:%p ${adminUsername}@${hub.outputs.fqdn}" ${adminUsername}@${data.outputs.vmPrivateIp}'
}
