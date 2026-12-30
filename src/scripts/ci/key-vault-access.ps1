#!/usr/bin/env pwsh
<#
.SYNOPSIS  Lets this runner through the Key Vault firewall and waits until secrets are readable (-Close removes it again).
#>
param([switch]$Close)
. "$PSScriptRoot/../common.ps1"
$settings = Get-Settings
$vault = (Get-State).keyVaultName
if (-not $vault) { Write-Info 'no Key Vault yet'; return }
$rule = "$(Get-MyPublicIp)/32"
if ($Close) {
    try { Invoke-Az keyvault network-rule remove --name $vault --resource-group $settings.resourceGroup --ip-address $rule | Out-Null; Write-Done 'runner removed from the Key Vault firewall' }
    catch { Write-Warn 'could not remove the runner from the Key Vault firewall' }
    return
}
Set-KeyVaultAllowlist -VaultName $vault -ResourceGroup $settings.resourceGroup -Ip $rule.Split('/')[0]
if ($InCi) {   # the vault may have been built by someone else
    Set-RoleAssignment -PrincipalId (Invoke-Az ad sp show --id $env:AZURE_CLIENT_ID).id -Role 'Key Vault Secrets Officer' `
        -Scope (Invoke-Az keyvault show --name $vault --resource-group $settings.resourceGroup).id
}
for ($n = 1; ; $n++) {
    # A new firewall rule or role takes effect after a few minutes.
    try { Invoke-Az keyvault secret list --vault-name $vault --query '[].name' | Out-Null; break }
    catch { if ($n -ge 20) { throw }; Write-Info "Key Vault isn't reachable yet ($n/20) - waiting 30 s"; Start-Sleep -Seconds 30 }
}
Write-Done "Key Vault $vault is reachable"
