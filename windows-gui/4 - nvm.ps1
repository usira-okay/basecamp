#requires -Version 5.1
if (-not (. (Join-Path $PSScriptRoot 'Common.ps1') -CallerPath $PSCommandPath -SkipAdminCheck)) { return }

if (-not (Get-Command nvm -ErrorAction SilentlyContinue)) {
    throw 'nvm 未安裝，請先執行第 2 階段安裝 NVM for Windows，再重新開啟一般權限的 PowerShell。'
}

Write-Host '透過 nvm 安裝並啟用最新 LTS 版 Node.js'
Invoke-ExternalCommand -FilePath nvm -ArgumentList @('install', 'lts')
Invoke-ExternalCommand -FilePath nvm -ArgumentList @('use', 'lts')

Write-Host 'Node.js LTS 已安裝並設為預設版本。請重新開啟一般權限的 PowerShell 後繼續第 5 階段。' -ForegroundColor Green
Pause
