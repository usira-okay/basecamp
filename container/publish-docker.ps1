<#
.SYNOPSIS
使用共用 Dockerfile 建置並發布開發映像。
.PARAMETER EnvFile
指定發布設定檔；省略時使用 windows/.env，不存在才相容讀取根目錄 .env。
.PARAMETER ShowLatest
只查詢 Docker Hub 最近推送的版本 tag（排除 latest）後結束，不登入、不建置、不推送；
僅需 DOCKERHUB_USERNAME 與 DOCKERHUB_REPOSITORY，且 repository 須為公開。
.DESCRIPTION
設定優先順序：命令列參數 > 環境變數 > 設定檔。設定檔需含 DOCKERHUB_USERNAME、
DOCKERHUB_REPOSITORY、DOCKERHUB_TOKEN。請在 container 目錄執行。
.EXAMPLE
.\publish-docker.ps1
以設定檔的 DOCKERHUB_TAG（預設 latest）發布。
.EXAMPLE
.\publish-docker.ps1 -Tag 1.0.0
發布 1.0.0，不更新 latest。
.EXAMPLE
.\publish-docker.ps1 -Tag 1.0.0 -AlsoTagLatest
發布 1.0.0 並同步更新 latest。
.EXAMPLE
.\publish-docker.ps1 -EnvFile .\linux\.env -Tag 1.0.0
改用指定的設定檔。
.EXAMPLE
.\publish-docker.ps1 -SkipLogin -Tag 1.0.0
已執行過 docker login 時略過登入。
.EXAMPLE
.\publish-docker.ps1 -ShowLatest
只查詢 Docker Hub 最新版本，不發布。
#>
[CmdletBinding()]
param(
    [string]$Repository,
    [string]$Tag,
    [string]$Username,
    [switch]$SkipLogin,
    [switch]$AlsoTagLatest,
    [switch]$ShowLatest,
    [string]$EnvFile
)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $projectRoot "windows/.env"
    if (-not (Test-Path -LiteralPath $EnvFile)) {
        $EnvFile = Join-Path $projectRoot ".env"
    }
}

function Get-DotEnvValue {
    param(
        [string]$Path,
        [string]$Name
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    $line = Get-Content -LiteralPath $Path | Where-Object {
        $_ -match "^\s*$([regex]::Escape($Name))\s*="
    } | Select-Object -First 1

    if ($null -eq $line) {
        return $null
    }

    $value = ($line -replace "^\s*$([regex]::Escape($Name))\s*=\s*", "").Trim()
    if (($value.StartsWith('"') -and $value.EndsWith('"')) -or
        ($value.StartsWith("'") -and $value.EndsWith("'"))) {
        $value = $value.Substring(1, $value.Length - 2)
    }

    return $value
}

function Get-Setting {
    param(
        [string]$Name,
        [string]$FallbackName
    )

    $value = [Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrWhiteSpace($value)) {
        $value = Get-DotEnvValue -Path $EnvFile -Name $Name
    }

    if ([string]::IsNullOrWhiteSpace($value) -and $FallbackName) {
        $value = [Environment]::GetEnvironmentVariable($FallbackName)
        if ([string]::IsNullOrWhiteSpace($value)) {
            $value = Get-DotEnvValue -Path $EnvFile -Name $FallbackName
        }
    }

    return $value
}

# 顯示 Docker Hub 最近推送的版本 tag（排除 latest）；僅支援公開 repository，不需要 docker CLI。
function Show-LatestVersion {
    # ordering=last_updated 實測為由新到舊；排除 latest 後只需前 2 筆。
    $uri = "https://hub.docker.com/v2/repositories/$Username/$Repository/tags?page_size=2&ordering=last_updated"
    $latest = (Invoke-RestMethod -Uri $uri).results |
        Where-Object { $_.name -ne "latest" } |
        Select-Object -First 1

    if ($null -eq $latest) {
        Write-Host "Docker Hub 上尚無 latest 以外的版本 tag：$Username/$Repository"
    } else {
        Write-Host "Docker Hub 最新版本：$Username/$Repository`:$($latest.name)"
    }
}

$Username = if ([string]::IsNullOrWhiteSpace($Username)) {
    Get-Setting -Name "DOCKERHUB_USERNAME"
} else {
    $Username
}
$Repository = if ([string]::IsNullOrWhiteSpace($Repository)) {
    Get-Setting -Name "DOCKERHUB_REPOSITORY"
} else {
    $Repository
}
$Tag = if ([string]::IsNullOrWhiteSpace($Tag)) {
    $configuredTag = Get-Setting -Name "DOCKERHUB_TAG"
    if ([string]::IsNullOrWhiteSpace($configuredTag)) { "latest" } else { $configuredTag }
} else {
    $Tag
}
$token = Get-Setting -Name "DOCKERHUB_TOKEN" -FallbackName "DOCKER_ACCESS_TOKEN"

if ([string]::IsNullOrWhiteSpace($Username)) {
    throw "請設定 DOCKERHUB_USERNAME，或使用 -Username。"
}
if ([string]::IsNullOrWhiteSpace($Repository)) {
    throw "請設定 DOCKERHUB_REPOSITORY，或使用 -Repository。"
}
if ($Repository -notmatch "^[a-z0-9]+([._-][a-z0-9]+)*$") {
    throw "Repository 名稱格式無效：$Repository"
}

if ($ShowLatest) {
    Show-LatestVersion
    return
}

if ($Tag -notmatch "^[a-zA-Z0-9][a-zA-Z0-9._-]*$") {
    throw "Tag 格式無效：$Tag"
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw "找不到 docker CLI，請先安裝 Docker Desktop 或 Docker Engine。"
}

$image = "$Username/$Repository`:$Tag"
$latestImage = "$Username/$Repository`:latest"

if (-not $SkipLogin) {
    if ([string]::IsNullOrWhiteSpace($token)) {
        throw "請設定 DOCKERHUB_TOKEN（或既有的 DOCKER_ACCESS_TOKEN），或使用 -SkipLogin。"
    }

    $token | docker login --username $Username --password-stdin
    if ($LASTEXITCODE -ne 0) {
        throw "Docker Hub 登入失敗。"
    }
}

Push-Location $projectRoot
try {
    docker build --platform linux/amd64 --tag $image .
    if ($LASTEXITCODE -ne 0) {
        throw "Docker image build 失敗。"
    }

    docker push $image
    if ($LASTEXITCODE -ne 0) {
        throw "Docker image push 失敗。"
    }

    if ($AlsoTagLatest -and $Tag -ne "latest") {
        docker tag $image $latestImage
        if ($LASTEXITCODE -ne 0) {
            throw "Docker latest tag 建立失敗。"
        }

        docker push $latestImage
        if ($LASTEXITCODE -ne 0) {
            throw "Docker latest image push 失敗。"
        }
    }
}
finally {
    Pop-Location
}

if ($AlsoTagLatest -and $Tag -ne "latest") {
    Write-Host "已發布 $image 與 $latestImage"
} else {
    Write-Host "已發布 $image"
}
