#!/usr/bin/env pwsh
<#
.SYNOPSIS  Keeps state/outputs.json and state/answer_key.json between workflow jobs, in the private 'deploy-state'
           container of the PoC's own storage account. (Workflow artifacts of a public repository are public.)
#>
param([Parameter(Mandatory)][ValidateSet('pull', 'push')][string]$Action)
. "$PSScriptRoot/../common.ps1"
$settings = Get-Settings
$suffix = $env:NAME_SUFFIX
$account = $settings.names.storageAccount.Replace('{suffix}', $suffix)
$container = 'deploy-state'
$files = 'outputs.json', 'answer_key.json'
$dir = Join-Path $PocRoot 'state'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

if (@(Invoke-Az storage account list --query "[?name=='$account'].name").Count -eq 0) {
    Write-Info "storage account $account doesn't exist yet - nothing to $Action"; return
}
if ($Action -eq 'push') {
    Invoke-Az storage container-rm create --storage-account $account --resource-group $settings.resourceGroup --name $container | Out-Null
    foreach ($f in $files) {
        $path = Join-Path $dir $f
        if (Test-Path $path) {
            Invoke-AzRetry storage blob upload --auth-mode login --account-name $account --container-name $container `
                --name $f --file $path --overwrite true --no-progress | Out-Null
            Write-Done "saved $f"
        }
    }
} else {
    if (@(Invoke-Az storage container-rm list --storage-account $account --resource-group $settings.resourceGroup --query "[?name=='$container'].name").Count -eq 0) {
        Write-Info 'no saved state yet'; return
    }
    # The very first run may not have the data role on an existing storage account yet; step 10 assigns it.
    try { $blobs = @(Invoke-Az storage blob list --auth-mode login --account-name $account --container-name $container --query '[].name') }
    catch { Write-Warn "saved state isn't readable yet - it will be rebuilt"; return }
    foreach ($f in $files | Where-Object { $_ -in $blobs }) {
        Invoke-Az storage blob download --auth-mode login --account-name $account --container-name $container `
            --name $f --file (Join-Path $dir $f) --no-progress | Out-Null
        Write-Done "restored $f"
    }
}
