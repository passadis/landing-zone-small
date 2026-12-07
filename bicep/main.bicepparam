using 'main.bicep'

// deploy.ps1 sets these environment variables; defaults apply when they are missing.
param location = readEnvironmentVariable('LZ_LOCATION', 'westeurope')
param sshPublicKey = readEnvironmentVariable('LZ_SSH_PUBLIC_KEY', '')
param adminSshSourceCidr = readEnvironmentVariable('LZ_ADMIN_SSH_CIDR', '')

param namePrefix = 'lzbicep'
param vmSize = 'Standard_B1s'
param adminUsername = 'azureuser'

param tags = {
  owner: 'platform-team'
}
