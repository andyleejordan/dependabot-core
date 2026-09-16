// The resource API version is not a package dependency.
resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: 'example'
  location: 'eastus'
}

module storage 'br/public:avm/res/storage/storage-account:0.18.0' = {
  name: 'storage'
  params: {
    name: storageAccount.name
  }
}
