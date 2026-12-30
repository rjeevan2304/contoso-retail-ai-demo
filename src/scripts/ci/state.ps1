#!/usr/bin/env pwsh
<#
.SYNOPSIS  Keeps state/outputs.json, state/answer_key.json and the list of finished steps between workflow jobs, in the private 'deploy-state'
           container of the PoC's own storage account. (Workflow artifacts of a public repository are public.)
#>
param([Parameter(Mandatory)][ValidateSet('pull', 'push')][string]$Action)
. "$PSScriptRoot/../common.ps1"
$settings = Get-Settings
$suffix = $env:NAME_SUFFIX
$account = $settings.names.storageAccount.Replace('{suffix}', $suffix)
$container = 'deploy-state'
$files = 'outputs.json', 'answer_key.json', 'steps.txt'
$dir = Join-Path $PocRoot 'state'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

if (@(Invoke-Az storage account list --query "[?name=='$account'].name").Count -eq 0) {
    # Another copy in the same resource group means NAME_SUFFIX is wrong: don't build a second one by accident.
    $prefix = $settings.names.storageAccount.Replace('{suffix}', '')
    $others = @(Invoke-Az storage account list --query "[?resourceGroup=='$($settings.resourceGroup)' && starts_with(name, '$prefix')].name")
    if ($InCi -and $Action -eq 'pull' -and $env:REBUILD -ne 'true' -and $others.Count -gt 0) {
        throw "$($others -join ', ') already exists, but NAME_SUFFIX is '$suffix', so this run would build a second copy. Set NAME_SUFFIX to '$($others[0].Substring($prefix.Length))', or tick 'Rebuild everything'."
    }
    Write-Info "storage account $account doesn't exist yet - nothing to $Action"; return
}
$stepDir = Join-Path $dir 'steps'
if ($Action -eq 'push') {
    if (Test-Path $stepDir) { Get-ChildItem $stepDir -File | ForEach-Object Name | Sort-Object | Set-Content (Join-Path $dir 'steps.txt') -Encoding utf8 }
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
        if ($InCi -and $env:REBUILD -ne 'true') {
            throw "This copy was built somewhere else and its list of finished steps isn't saved, so this run would rebuild everything. Run 'bash src/deploy-cloud-shell.sh' in Cloud Shell once to save it, or tick 'Rebuild everything'."
        }
        Write-Info 'no saved state yet'; return
    }
    # Someone else (for example Cloud Shell) may have built this copy: a workflow that owns the subscription lets itself in.
    if ($InCi) {
        $me = (Invoke-Az ad sp show --id $env:AZURE_CLIENT_ID).id
        $scope = (Invoke-Az storage account show --name $account --resource-group $settings.resourceGroup).id
        Set-RoleAssignment -PrincipalId $me -Role 'Storage Blob Data Contributor' -Scope $scope
    }
    # Never carry on without the list of finished steps: that would rebuild everything. A new role takes a few minutes.
    $blobs = @(Invoke-AzRetry -Attempts 20 -DelaySeconds 30 storage blob list --auth-mode login --account-name $account --container-name $container --query '[].name')
    foreach ($f in $files | Where-Object { $_ -in $blobs }) {
        Invoke-Az storage blob download --auth-mode login --account-name $account --container-name $container `
            --name $f --file (Join-Path $dir $f) --no-progress | Out-Null
        Write-Done "restored $f"
    }
    $built = (Get-State)['foundryDeployment']
    if ($InCi -and $env:REBUILD -ne 'true' -and $built -and $built -ne $settings.foundry.deploymentName) {
        throw "This copy uses the model $built, but FOUNDRY_MODEL is $($settings.foundry.deploymentName). Set it to $built, or tick 'Rebuild everything'."
    }
    $list = Join-Path $dir 'steps.txt'
    if (Test-Path $list) {
        New-Item -ItemType Directory -Force -Path $stepDir | Out-Null
        Get-Content $list | Where-Object { $_ -match '^[a-z0-9-]+$' } | ForEach-Object { New-Item -ItemType File -Force -Path (Join-Path $stepDir $_) | Out-Null }
        Write-Done "$(@(Get-ChildItem $stepDir -File).Count) finished steps found"
    }
}
