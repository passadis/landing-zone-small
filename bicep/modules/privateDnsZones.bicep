// Shared platform service in the hub: private DNS zones for Key Vault and Blob private endpoints.
import { privateDnsZoneIds } from 'types.bicep'

param tags object

resource keyVaultZone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: 'privatelink.vaultcore.azure.net'
  location: 'global'
  tags: tags
}

resource blobZone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: 'privatelink.blob.${environment().suffixes.storage}'
  location: 'global'
  tags: tags
}

output zoneIds privateDnsZoneIds = {
  keyVault: keyVaultZone.id
  blob: blobZone.id
}

output zoneNames string[] = [keyVaultZone.name, blobZone.name]
