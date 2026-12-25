#requires -Version 5.1

<#
.SYNOPSIS
複製公私鑰並驗證金鑰登入，再以 setup-linux-host.sh 設定 Linux SSH、sudo 免密碼、時區、Git 與 Docker，以及登入帳號的 ssh-agent。
.DESCRIPTION
先在 Windows 本機檢查公私鑰配對，透過目前可用的 SSH 登入方式將公私鑰以原檔名複製至 Linux 登入帳號的 ~/.ssh，
並將公鑰加入 authorized_keys；Windows 原檔保留，私鑰副本保留加密與保護密語。
以指定私鑰驗證金鑰登入成功後，開一條互動 SSH 連線，將同目錄的 setup-linux-host.sh 傳到遠端暫存檔並執行：
system 階段以 root（sudo 或 root 登入）依序限定 SSH 公鑰登入、設定 sudo 免密碼、設定時區、安裝 Git 與 Docker；
agent 階段以登入帳號本人設定 ssh-agent，並載入剛複製的私鑰，再安裝 zsh、oh-my-zsh 與 Powerlevel10k。最後再以指定私鑰驗證一次金鑰登入。
登入帳號必須已具備 sudo 權限，或直接使用 root；執行前請保留原有 SSH 連線。
任一步驟失敗會立即停止；失敗步驟本身的變更由 Bash 腳本回復，已完成的步驟不會自動回復。
.PARAMETER HostName
Linux 主機的實際 DNS 名稱或 IP 位址；不支援僅定義於 SSH 設定中的主機別名或 ProxyJump。
.PARAMETER UserName
SSH 登入帳號，也是授予 sudo 免密碼權限及設定 ssh-agent 的帳號。
.PARAMETER Port
所有 SSH 連線共用的連接埠，預設為 22。
.PARAMETER PublicKeyPath
複製到 Linux ~/.ssh 的 Windows OpenSSH 公鑰路徑，保留原檔名。省略時為 $env:USERPROFILE\.ssh\id_ed25519.pub。
.PARAMETER PrivateKeyPath
複製到 Linux ~/.ssh 的對應私鑰路徑，保留原檔名與加密。省略時從公鑰路徑移除 .pub 副檔名推導。
.PARAMETER TimeZone
主機時區名稱。省略時使用本機非空的 TZ 環境變數，否則為 Asia/Taipei；格式會在修改主機前檢查。
.EXAMPLE
.\linux-host\setup-linux-host.ps1 -HostName 192.0.2.10 -UserName alice
.EXAMPLE
.\linux-host\setup-linux-host.ps1 -HostName linux.example.com -UserName alice `
    -Port 2222 `
    -PublicKeyPath 'C:\Keys\alice.pub' `
    -PrivateKeyPath 'C:\Keys\alice' `
    -TimeZone Asia/Taipei
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^(?!-)[A-Za-z0-9_.:%-]+\z')]
    [string]$HostName,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z_][A-Za-z0-9_-]*[$]?\z')]
    [string]$UserName,

    [ValidateRange(1, 65535)]
    [int]$Port = 22,

    [string]$PublicKeyPath,
    [string]$PrivateKeyPath,

    [string]$TimeZone = $(if ($env:TZ) { $env:TZ } else { 'Asia/Taipei' })
)

$ErrorActionPreference = 'Stop'
$timeZonePattern = '^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*\z'
$defaultPublicKeyPath = Join-Path $env:USERPROFILE '.ssh/id_ed25519.pub'
$setupScriptPath = Join-Path $PSScriptRoot 'setup-linux-host.sh'
$reservedFileNames = @(
    'authorized_keys', 'authorized_keys2', 'config', 'config-work', 'known_hosts', 'known_hosts2',
    'environment', 'rc', 'basecamp-ssh-agent.sh'
)
$messages = @{
    MissingCommand = '找不到必要指令：{0}。請先安裝 Windows OpenSSH Client。'
    MissingScript = '找不到必要的 Bash 腳本：{0}'
    InvalidTimeZone = '時區格式不支援：{0}。請使用 Asia/Taipei、Etc/GMT+8 或 UTC 等識別名稱。'
    MissingPublicKey = '找不到公鑰檔案：{0}'
    MissingPrivateKey = '找不到對應私鑰：{0}。請使用 -PrivateKeyPath 指定。'
    PrivateKeyRequired = '公鑰檔名不是 .pub 結尾，請使用 -PrivateKeyPath 指定對應私鑰。'
    InvalidPublicKey = '公鑰必須是有效、單行的 OpenSSH 公鑰。'
    InvalidPrivateKey = '無法讀取私鑰的公開部分，請確認私鑰與保護密語。'
    KeyMismatch = '公鑰與私鑰不相符，已停止連線。'
    InvalidKeyName = '金鑰檔名無法用於 Linux ~/.ssh：{0}。檔名不得重複、含路徑或控制字元，也不得使用 SSH 保留名稱。'
    CheckKey = '正在本機檢查金鑰配對；私鑰有保護密語時，請依提示輸入。'
    InstallKey = '正在將公私鑰複製至 Linux 登入帳號的 ~/.ssh，並安裝登入公鑰；首次連線請使用目前可用的 SSH 登入方式。'
    InstallFailed = '公私鑰安裝失敗，已停止，未修改 SSH 登入政策。'
    VerifyKey = '正在驗證指定金鑰登入。'
    VerifyFailed = '指定金鑰登入失敗，已停止，未修改 SSH 登入政策。'
    RunSetup = '金鑰登入成功，開始執行 setup-linux-host.sh；請依提示輸入 sudo 密碼與私鑰保護密語。'
    SetupFailed = 'setup-linux-host.sh 未成功完成；請查看遠端訊息並保留原有 SSH 連線。'
    FinalVerifyFailed = '設定已套用，但最後的金鑰登入驗證失敗；請保留原有 SSH 連線並檢查主機。'
    Done = '完成：公私鑰已複製，SSH 僅允許公鑰登入，sudo 免密碼、主機時區、Git 與 Docker，以及登入帳號的 ssh-agent 與 zsh／Powerlevel10k 皆已設定。'
}

function ConvertTo-RemoteBashCommand {
    <#
    .SYNOPSIS
    將不含私鑰內容的 UTF-8 Bash 腳本編碼到遠端命令，保留標準輸入供資料傳輸或互動使用。
    #>
    param([string]$ScriptText)

    $normalized = $ScriptText.Replace("`r`n", "`n")
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($normalized))
    return ('bash -o pipefail -c ''source <(printf %s {0} | base64 -d)''' -f $encoded)
}

function ConvertTo-GzipBase64 {
    <#
    .SYNOPSIS
    將文字轉為 LF 換行的 UTF-8，再以 gzip 壓縮並編碼為 Base64。
    #>
    param([string]$Text)

    # 未壓縮的腳本經兩層 Base64 會超過 Windows 命令列 32767 字元上限，因此先壓縮。
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text.Replace("`r`n", "`n"))
    $memory = New-Object IO.MemoryStream
    $gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionMode]::Compress)
    $gzip.Write($bytes, 0, $bytes.Length)
    $gzip.Dispose()
    return [Convert]::ToBase64String($memory.ToArray())
}

function Invoke-LinuxHostSetup {
    <#
    .SYNOPSIS
    依序確認本機金鑰、安全複製公私鑰、驗證登入，再於單一互動連線執行 setup-linux-host.sh 的兩個階段。
    #>
    param(
        [string]$HostName,
        [string]$UserName,
        [int]$Port,
        [string]$PublicKeyPath,
        [string]$PrivateKeyPath,
        [string]$TimeZone
    )

    if ($TimeZone -cnotmatch $timeZonePattern) {
        throw ($messages.InvalidTimeZone -f $TimeZone)
    }
    foreach ($commandName in @('ssh.exe', 'ssh-keygen.exe')) {
        if (-not (Get-Command $commandName -CommandType Application -ErrorAction SilentlyContinue)) {
            throw ($messages.MissingCommand -f $commandName)
        }
    }
    if (-not (Test-Path -LiteralPath $setupScriptPath -PathType Leaf)) {
        throw ($messages.MissingScript -f $setupScriptPath)
    }

    if ([string]::IsNullOrWhiteSpace($PublicKeyPath)) {
        $PublicKeyPath = $defaultPublicKeyPath
    }
    if (-not (Test-Path -LiteralPath $PublicKeyPath -PathType Leaf)) {
        throw ($messages.MissingPublicKey -f $PublicKeyPath)
    }
    $publicPath = (Resolve-Path -LiteralPath $PublicKeyPath).ProviderPath
    $privatePath = $PrivateKeyPath
    if ([string]::IsNullOrWhiteSpace($privatePath)) {
        if (-not $publicPath.EndsWith('.pub', [StringComparison]::OrdinalIgnoreCase)) {
            throw $messages.PrivateKeyRequired
        }
        $privatePath = [IO.Path]::ChangeExtension($publicPath, $null)
    }
    if (-not (Test-Path -LiteralPath $privatePath -PathType Leaf)) {
        throw ($messages.MissingPrivateKey -f $privatePath)
    }
    $privatePath = (Resolve-Path -LiteralPath $privatePath).ProviderPath
    $publicFileName = [IO.Path]::GetFileName($publicPath)
    $privateFileName = [IO.Path]::GetFileName($privatePath)
    foreach ($fileName in @($publicFileName, $privateFileName)) {
        if ([string]::IsNullOrEmpty($fileName) -or $fileName -cin @('.', '..') -or
            $fileName -match '[/\\\p{Cc}\p{Cf}]' -or $reservedFileNames -ccontains $fileName) {
            throw ($messages.InvalidKeyName -f $fileName)
        }
    }
    if ($publicFileName -ceq $privateFileName) {
        throw ($messages.InvalidKeyName -f $publicFileName)
    }

    $publicKeyText = [IO.File]::ReadAllText($publicPath, [Text.Encoding]::UTF8).Replace("`r`n", "`n")
    if (-not $publicKeyText.EndsWith("`n")) {
        $publicKeyText += "`n"
    }
    $publicKey = $publicKeyText.Trim()
    if ([string]::IsNullOrWhiteSpace($publicKey) -or $publicKey -match '[\r\n]') {
        throw $messages.InvalidPublicKey
    }
    ssh-keygen.exe -l -f $publicPath | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw $messages.InvalidPublicKey
    }

    Write-Information $messages.CheckKey -InformationAction Continue
    $derivedPublicKey = ssh-keygen.exe -y -f $privatePath
    if ($LASTEXITCODE -ne 0) {
        throw $messages.InvalidPrivateKey
    }
    $publicFields = $publicKey -split '\s+', 3
    $derivedFields = ($derivedPublicKey -join "`n").Trim() -split '\s+', 3
    if ($derivedFields.Count -lt 2 -or
        $publicFields[0] -cne $derivedFields[0] -or $publicFields[1] -cne $derivedFields[1]) {
        throw $messages.KeyMismatch
    }

    $privateKeyText = [IO.File]::ReadAllText($privatePath, [Text.Encoding]::UTF8).Replace("`r`n", "`n")
    if (-not $privateKeyText.EndsWith("`n")) {
        $privateKeyText += "`n"
    }
    $privateKeyBytes = [Text.Encoding]::UTF8.GetBytes($privateKeyText)
    $privatePayload = [Convert]::ToBase64String($privateKeyBytes)
    $publicNameBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($publicFileName))
    $privateNameBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($privateFileName))

    $connectionArguments = @('-p', [string]$Port, '-l', $UserName, '-o', 'ControlPath=none')
    $keyArguments = @(
        '-F', 'none', '-o', 'IdentitiesOnly=yes', '-o', 'CertificateFile=none',
        '-o', 'PreferredAuthentications=publickey', '-i', $privatePath
    ) + $connectionArguments
    $keyBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($publicKey))
    $publicFileBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($publicKeyText))
    $installScript = @'
set -euo pipefail
umask 077
declare -Ar MESSAGES=(
    [directory]='SSH 目錄必須是登入帳號擁有的一般目錄，不能是符號連結：'
    [target]='目標必須是登入帳號擁有、可讀且無硬連結的一般檔案，不能是符號連結：'
    [conflict]='遠端同名金鑰內容不同，已保留原檔並停止安裝：'
    [payload]='未完整收到私鑰，已停止安裝。'
    [create]='無法建立目標檔案，可能已由其他程序建立；已停止且不覆寫：'
)
fail() {
    printf '錯誤：%s %s\n' "${MESSAGES[$1]}" "${2:-}" >&2
    exit 1
}
check_target() {
    local target="$1"
    [[ ! -L "$target" ]] || fail target "$target"
    [[ ! -e "$target" ]] || {
        [[ -f "$target" && -O "$target" && -r "$target" &&
           "$(stat -c %h -- "$target")" == 1 ]] || fail target "$target"
    }
}
ssh_dir="$HOME/.ssh"
[[ ! -L "$ssh_dir" ]] || fail directory "$ssh_dir"
if [[ -e "$ssh_dir" ]]; then
    [[ -d "$ssh_dir" && -O "$ssh_dir" ]] || fail directory "$ssh_dir"
else
    mkdir -m 700 -- "$ssh_dir"
fi
chmod 700 "$ssh_dir"
work_dir="$(mktemp -d "$ssh_dir/.setup-linux-host-keys.XXXXXX")"
trap 'rm -rf -- "$work_dir"' EXIT
trap 'exit 1' HUP INT TERM
public_name="$(printf '%s' '__PUBLIC_NAME_BASE64__' | base64 -d)"
private_name="$(printf '%s' '__PRIVATE_NAME_BASE64__' | base64 -d)"
public_target="$ssh_dir/$public_name"
private_target="$ssh_dir/$private_name"
key_file="$ssh_dir/authorized_keys"
public_key="$(printf '%s' '__PUBLIC_KEY_BASE64__' | base64 -d)"
# 私鑰只從 SSH 標準輸入讀取；去掉 PowerShell 管線附加的換行。
tr -d '\r\n' | base64 -d > "$work_dir/private"
[[ -s "$work_dir/private" && "$(wc -c < "$work_dir/private")" -eq __PRIVATE_BYTE_LENGTH__ ]] || fail payload
printf '%s' '__PUBLIC_FILE_BASE64__' | base64 -d > "$work_dir/public"
chmod 644 "$work_dir/public"
for target in "$private_target" "$public_target" "$key_file"; do
    check_target "$target"
done
private_exists=0
public_exists=0
authorized_exists=0
if [[ -f "$private_target" ]]; then
    cmp -s -- "$work_dir/private" "$private_target" || fail conflict "$private_target"
    private_exists=1
fi
if [[ -f "$public_target" ]]; then
    cmp -s -- "$work_dir/public" "$public_target" || fail conflict "$public_target"
    public_exists=1
fi
if [[ -f "$key_file" ]]; then
    authorized_exists=1
fi
# ln 在相同檔案系統原子建立檔案，禁止覆寫檢查後才出現的同名檔案。
if [[ "$private_exists" == 0 ]]; then
    ln -- "$work_dir/private" "$private_target" || fail create "$private_target"
fi
if [[ "$public_exists" == 0 ]]; then
    ln -- "$work_dir/public" "$public_target" || fail create "$public_target"
fi
if [[ "$authorized_exists" == 0 ]]; then
    : > "$work_dir/authorized_keys"
    ln -- "$work_dir/authorized_keys" "$key_file" || fail create "$key_file"
fi
chmod 600 "$private_target" "$key_file"
chmod 644 "$public_target"
# 先加換行，避免原檔最後一行沒有換行而破壞既有金鑰。
if ! grep -Fxq -- "$public_key" "$key_file"; then
    printf '\n%s\n' "$public_key" >> "$key_file"
fi
'@
    $installScript = $installScript.Replace('__PUBLIC_KEY_BASE64__', $keyBase64)
    $installScript = $installScript.Replace('__PUBLIC_FILE_BASE64__', $publicFileBase64)
    $installScript = $installScript.Replace('__PUBLIC_NAME_BASE64__', $publicNameBase64)
    $installScript = $installScript.Replace('__PRIVATE_NAME_BASE64__', $privateNameBase64)
    $installScript = $installScript.Replace('__PRIVATE_BYTE_LENGTH__', $privateKeyBytes.Length.ToString([Globalization.CultureInfo]::InvariantCulture))
    $installCommand = ConvertTo-RemoteBashCommand $installScript
    Write-Information $messages.InstallKey -InformationAction Continue
    # 輸入僅含 Base64 ASCII；局部固定編碼，私鑰不進入遠端命令列或 PTY。
    $OutputEncoding = New-Object System.Text.ASCIIEncoding
    $privatePayload | ssh.exe -T @connectionArguments -- $HostName $installCommand
    if ($LASTEXITCODE -ne 0) {
        throw $messages.InstallFailed
    }

    Write-Information $messages.VerifyKey -InformationAction Continue
    ssh.exe @keyArguments -- $HostName 'true'
    if ($LASTEXITCODE -ne 0) {
        throw $messages.VerifyFailed
    }

    $setupText = [IO.File]::ReadAllText($setupScriptPath, [Text.Encoding]::UTF8)
    $runScript = @'
set -euo pipefail
umask 077
script_path="$(mktemp)"
trap 'rm -f -- "$script_path"' EXIT
trap 'exit 1' HUP INT TERM
printf '%s' '__SETUP_SCRIPT_GZIP_BASE64__' | base64 -d | gzip -dc > "$script_path"
private_key_name="$(printf '%s' '__PRIVATE_KEY_NAME_BASE64__' | base64 -d)"
# 保留互動終端供 sudo 密碼與私鑰保護密語輸入。
if [[ "$EUID" -eq 0 ]]; then
    bash "$script_path" system '__USER_NAME__' '__TIME_ZONE__' </dev/tty
else
    sudo bash "$script_path" system '__USER_NAME__' '__TIME_ZONE__' </dev/tty
fi
# 使用者設定必須由登入帳號寫入；此時 sudo 已免密碼，僅供 apt 安裝使用。
bash "$script_path" agent "$private_key_name" </dev/tty
'@
    # 帳號與時區已通過不含引號的格式檢查，可安全放入單引號。
    $runScript = $runScript.Replace('__SETUP_SCRIPT_GZIP_BASE64__', (ConvertTo-GzipBase64 $setupText))
    $runScript = $runScript.Replace('__PRIVATE_KEY_NAME_BASE64__', $privateNameBase64)
    $runScript = $runScript.Replace('__USER_NAME__', $UserName)
    $runScript = $runScript.Replace('__TIME_ZONE__', $TimeZone)
    $runCommand = ConvertTo-RemoteBashCommand $runScript
    Write-Information $messages.RunSetup -InformationAction Continue
    ssh.exe -tt @keyArguments -o ForwardAgent=no -- $HostName $runCommand
    if ($LASTEXITCODE -ne 0) {
        throw $messages.SetupFailed
    }

    ssh.exe @keyArguments -- $HostName 'true'
    if ($LASTEXITCODE -ne 0) {
        throw $messages.FinalVerifyFailed
    }
    Write-Information $messages.Done -InformationAction Continue
}

Invoke-LinuxHostSetup -HostName $HostName -UserName $UserName -Port $Port `
    -PublicKeyPath $PublicKeyPath -PrivateKeyPath $PrivateKeyPath -TimeZone $TimeZone
