# Linux 純終端主機設定（linux-cli）

此目錄用於存放無頭（Headless）或純終端 Linux 主機執行開發用 Docker 容器所需的設定腳本與設定範本（若為 Ubuntu Desktop 26.04 圖形化桌面工作站，請改用彼此獨立的 [`../linux-gui/`](../linux-gui/) 流程）。

## 部署開發容器

主機設定與容器部署分開進行。`setup-linux-cli.ps1` 設定主機 SSH、sudo、時區，
安裝 Git／Docker 並將登入帳號加入 `docker` 群組，設定登入帳號的 ssh-agent，並建立
`~/basecamp` 下的預設掛載目錄；不會複製專案或啟動 Compose。

完成主機準備後，請依[容器文件（container/README.md）的 Linux 主機步驟](../container/README.md#linux-主機)
部署，使用 `container/linux/docker-compose.yml` 與 `container/linux/.env`：

1. Linux 主機須為 x86-64，安裝 rootful Docker Engine 與 Compose v2。主機安裝腳本
   支援 Ubuntu／Debian 的 apt 與 systemd；映像固定為 `linux/amd64`。
2. 將專案 checkout 或複製至 Linux，至少保留 `shared/`、`container/linux/` 與
   `container/docker/` 相對目錄結構。Windows／Linux 共用 `container/Dockerfile`
   與同一個 image；Compose 本身不執行建置。
3. 將 `container/linux/.env.example` 複製為 `container/linux/.env`，設定 image 與
   Linux 來源路徑。預設資料在 `~/basecamp`，由 `agent` 階段建立；`.claude.json` 必須是
   JSON 檔案，不能是目錄。自訂路徑須自行提前建立，詳見 `container/README.md`。
4. 可寫工作區與 backup 須讓映像固定的 UID/GID `1000:1000` 取得讀寫及目錄
   存取權；既有資料可由管理員設定適當群組或 ACL，容器不會遞迴改擁有者或放寬
   工作區權限。rootful socket 預設 `/var/run/docker.sock`，可用 `DOCKER_SOCK`
   改來源；容器會依 socket GID 加入群組，不會將主機 socket 改成所有人可寫。
5. 將容器登入用的客戶端 `.pub` 放入 `HOST_SSH_DIR`；設定主機的
   `~/.ssh/authorized_keys` 不會自動建立這些檔案，客戶端私鑰可留在 Windows。
   在防火牆／雲端安全群組允許 `SSH_PORT`，預設為 TCP 2223。

於專案根目錄執行：

```bash
cd container/linux
docker compose pull
docker compose up -d
docker compose ps
```

請以登入帳號本人執行、不要加 sudo，`~` 才會展開為該帳號的家目錄。

若透過 NordVPN Meshnet 從外部連入容器，需另外設定主機，詳見
[透過 NordVPN Meshnet 連入 basecamp 容器](NORDVPN-MESHNET.md)。

Windows 設定則位於 `container/windows/`。兩平台的 Compose project name（`basecamp`）與 named volume
名稱相同；請在各自主機使用對應目錄，勿在同一個 Docker daemon 同時啟動兩份。

## 一次完成 Linux 主機設定

此目錄只有兩支腳本：

- `setup-linux-cli.ps1`：在 Windows 執行，複製公私鑰並驗證金鑰登入，再透過 SSH
  在遠端執行 `setup-linux-cli.sh`。
- `setup-linux-cli.sh`：在 Linux 執行的實際設定，分為 `system` 與 `agent` 兩個階段，
  詳見 [setup-linux-cli.sh 的兩個階段](#setup-linux-clish-的兩個階段)。

在 Windows 的專案根目錄執行，將主機與登入帳號換成實際值：

```powershell
.\linux-cli\setup-linux-cli.ps1 -HostName 192.0.2.10 -UserName alice
```

可指定連接埠、公私鑰及主機時區：

```powershell
.\linux-cli\setup-linux-cli.ps1 `
    -HostName linux.example.com `
    -UserName alice `
    -Port 2222 `
    -PublicKeyPath 'C:\Keys\alice.pub' `
    -PrivateKeyPath 'C:\Keys\alice' `
    -TimeZone Asia/Taipei
```

需要 Windows PowerShell 5.1 或 PowerShell 7，以及 Windows OpenSSH Client 提供的
`ssh.exe`、`ssh-keygen.exe`。Linux 帳號必須已能使用密碼或原有金鑰登入，並具備
sudo 權限，或直接使用 root；遠端須有 Bash、`base64`、`gzip` 與 `mktemp`，不需要
預先複製此專案。執行前請保留一條原有 SSH 連線。

`setup-linux-cli.ps1` 的執行流程：

1. 檢查時區格式，並在 Windows 本機檢查公私鑰是否配對；加密私鑰會要求輸入保護密語。
2. 使用目前可用的 SSH 登入方式，將兩份金鑰以原檔名複製至登入帳號的 `~/.ssh`，
   再將公鑰追加到 `authorized_keys`。
3. 以指定私鑰驗證公鑰登入，成功才繼續；失敗時不修改主機設定。
4. 開一條互動 SSH 連線，把 `setup-linux-cli.sh` 傳到遠端暫存檔，先以 root
   （登入帳號為 root 時直接執行，否則使用 sudo）執行 `system` 階段，再以登入帳號
   本人執行 `agent` 階段並載入第 2 步複製的私鑰。暫存檔於結束時清除。
5. 最後再以指定私鑰確認仍可登入。

請依終端機提示輸入登入密碼、sudo 密碼與私鑰保護密語。`agent` 階段執行時，
`system` 階段已設定 sudo 免密碼，不會再詢問 sudo 密碼。

時區依序取明確的 `-TimeZone`、本機 PowerShell 非空的 `$env:TZ`，最後才是
`Asia/Taipei`，對應 `${TZ:-Asia/Taipei}` 的預設行為。平台 `.env` 的 `TZ` 不會
自動匯入 PowerShell，也不會自動改變 Linux 主機時區；容器時區仍由各平台 `.env`
另外管理。名稱可使用 `Asia/Taipei`、`Etc/GMT+8`、`UTC` 等格式；空值、空白、
路徑跳脫與 shell 特殊字元會在修改主機前拒絕。

任一步驟失敗即停止。失敗的步驟由 `setup-linux-cli.sh` 回復本身尚未完成的變更，
已完成的步驟不會自動回復。

### 金鑰複製

未指定金鑰路徑時，預設使用以下標準 OpenSSH 金鑰配對：

- 公鑰：`$env:USERPROFILE\.ssh\id_ed25519.pub`
- 私鑰：`$env:USERPROFILE\.ssh\id_ed25519`

只指定 `-PublicKeyPath` 時，私鑰路徑由公鑰路徑移除 `.pub` 副檔名推導；公鑰不是
`.pub` 結尾時，必須以 `-PrivateKeyPath` 指定。

兩份檔案均保留 Windows 原檔及各自檔名，不會搬移或重新命名：

| Windows 來源 | Linux 登入帳號的副本 |
| --- | --- |
| `C:\Keys\alice` | `~/.ssh/alice` |
| `C:\Keys\alice.pub` | `~/.ssh/alice.pub` |

root 登入時目的目錄為 `/root/.ssh`。`.ssh`、私鑰、公鑰及 `authorized_keys` 權限
分別設為 `700`、`600`、`644`、`600`；保留原有授權，相同完整公鑰行不重複加入。

複製檔案時使用 UTF-8 無 BOM，換行統一為 LF 並保留必要的檔尾換行，不裁切私鑰內容、
解密或重新產生金鑰，原有加密與保護密語均保留。私鑰的 Base64 只透過強制 `ssh -T`
的標準輸入傳送，不放入命令列、日誌或本機暫存檔。

同名且內容相同的檔案可重跑；內容不同、使用 SSH 保留檔名，或目的檔為符號連結／
不安全檔型時，會先停止，不覆寫、不先追加公鑰授權，也不套用登入政策。

金鑰驗證與後續連線都限定指定的 Windows 私鑰，不讀取 SSH client 設定檔，
因此 `-HostName` 請提供實際 DNS 名稱或 IP；不支援僅定義於 `~/.ssh/config` 的
主機別名或 `ProxyJump`。私鑰不會自動匯入 Windows agent，也不會修改 Windows SSH 設定。

完成後再另開終端機確認金鑰登入：

```powershell
ssh -p 22 -o IdentitiesOnly=yes -i "$env:USERPROFILE\.ssh\id_ed25519" alice@192.0.2.10
```

請依實際連接埠、帳號與主機修改上述指令；`-i` 指定的是私鑰，不是 `.pub` 公鑰。

## setup-linux-cli.sh 的兩個階段

也可以在 **Linux 主機**的專案根目錄直接執行。請先確認已能使用金鑰登入，並保留
目前的 SSH 連線；直接執行時不會再要求確認金鑰登入。

```bash
sudo bash linux-cli/setup-linux-cli.sh system alice Asia/Taipei
bash linux-cli/setup-linux-cli.sh agent alice-key
```

| 階段 | 執行身分 | 內容 |
| --- | --- | --- |
| `system 使用者名稱 時區` | root（sudo 或直接以 root 登入） | 依序執行步驟 1 到 4 |
| `agent [私鑰檔名]` | 登入帳號本人，不得透過 sudo | 執行步驟 5 |

需要 Linux 與 Bash 4 以上；`system` 階段先檢查帳號與時區格式。帳號名稱須以英文
字母或底線開頭，後續可包含英數字、底線、連字號，結尾可加 `$`。

### 步驟 1：SSH 僅允許金鑰登入

備份 Linux 主機的 OpenSSH 設定，停用密碼與 keyboard-interactive 驗證，並限定使用
公鑰登入。通過設定檢查後，會自動重新載入執行中的 `ssh.service` 或 `sshd.service`。

腳本會在 `/etc/ssh/sshd_config` 開頭維護以下區塊，優先於後續 `Include` 的
全域設定；其餘原有設定保留，重複執行不會累積區塊：

```text
PubkeyAuthentication yes
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
```

套用前會檢查候選設定的語法與有效驗證方式，再將原檔備份為
`/etc/ssh/sshd_config.bak.隨機字串`，並顯示實際備份路徑。寫入後再次檢查，
成功才重新載入 SSH 服務；若寫入、檢查或重新載入失敗，會還原原檔。若已嘗試
重新載入，還原後也會嘗試重新載入原設定；恢復失敗時會顯示錯誤，請保留目前連線
並使用備份手動恢復。

支援範圍：

- 需要 OpenSSH 與 systemd。
- 只處理標準 `/etc/ssh/sshd_config`，服務必須處於執行狀態。設定檔為符號連結，
  或服務使用 `-f`、`-o` 自訂設定時會停止。
- `Match` 可覆寫全域驗證設定，因此只要主設定或遞迴 `Include` 內含活動的
  `Match` 規則，腳本就會停止並要求人工檢查，不會修改這些例外。
  此檢查使用 OpenSSH `-ddd` 的診斷訊息；診斷格式有版本相依性，仍須完成下方
  的實際登入驗證。
- 不修改 SSH 連接埠、root 登入政策或帳號密碼。私鑰本身的保護密語仍可能需要輸入。

套用後另開終端機確認仍能以金鑰登入，接著測試密碼與互動式驗證都會被拒絕：

```bash
ssh -o ControlPath=none -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive user@host
```

預期顯示 `Permission denied (publickey)`。自訂連接埠請加上 `-p 實際連接埠`。
確認結果正確後，再關閉舊的 SSH 連線。

如需還原，使用腳本顯示的實際備份路徑：

```bash
sudo cp -p /etc/ssh/sshd_config.bak.實際字串 /etc/ssh/sshd_config
sudo sshd -t
```

檢查通過後，依腳本原先使用的服務名稱擇一執行：

```bash
sudo systemctl reload ssh.service
```

```bash
sudo systemctl reload sshd.service
```

OpenSSH 設定細節可參考 [sshd_config 官方文件](https://man.openbsd.org/sshd_config.5)。

### 步驟 2：指定使用者 sudo 免密碼

建立 `/etc/sudoers.d/99-alice-nopasswd`（以帳號 `alice` 為例），擁有者設為
`root:root`、權限設為 `0440`，內容如下：

```sudoers
alice ALL=(ALL:ALL) NOPASSWD: ALL
```

這會允許指定帳號免密碼，以任何使用者與群組身分執行所有命令。
腳本會先檢查既有 sudoers 與候選規則，套用後再次檢查完整設定，並切換成
指定帳號實測 `sudo -k -n -- id -u`，確認不依賴密碼驗證快取也能取得 root 權限。
驗證失敗時會刪除本次新增的規則；驗證通過後，後續步驟失敗也不會刪除此規則。
重複執行不會累積規則。同名檔案若有不同內容、不是一般檔案或為符號連結，
腳本會停止並保留原檔。

需要 `sudo`、`visudo`、`runuser`。腳本只處理標準 `/etc/sudoers` 與
`/etc/sudoers.d`，不修改主設定；主設定須已有以下指令，舊寫法
`#includedir /etc/sudoers.d` 也支援：

```sudoers
@includedir /etc/sudoers.d
```

### 步驟 3：主機時區

執行 `timedatectl set-timezone`，再顯示 `timedatectl show --property=Timezone --value`
讀回的主機時區。需要執行中的 systemd 與支援 `show` 命令的 `timedatectl`；
主機未提供該時區時，`timedatectl` 會回報錯誤並停止流程。
支援的命令詳見 [timedatectl 官方文件](https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html)。

### 步驟 4：安裝 Git 與 Docker

支援使用 apt 與 systemd 的 Ubuntu、Debian，且 Docker 官方 stable 套件倉庫
必須支援主機的發行版代號與架構。需要可連線的套件倉庫。安裝來源與步驟依照
Docker 官方的 [Ubuntu 文件](https://docs.docker.com/engine/install/ubuntu/)及
[Debian 文件](https://docs.docker.com/engine/install/debian/)。

腳本會安裝 Git、Docker Engine、Docker CLI、containerd、Buildx 與 Compose 外掛，
並設定 Docker 服務開機自動啟動及立即啟動。完成後會驗證 Git 版本、Docker daemon
與 Compose 版本，並將指定帳號加入 `docker` 群組。`docker` 群組等同 root 權限；
此帳號已於步驟 2 取得免密碼 sudo，因此不額外擴大權限。重新登入後即可不加 sudo：

```bash
git --version
docker info
docker compose version
```

若已安裝 `docker.io`、`docker-compose`、`docker-compose-v2`、`docker-doc`、
`docker-buildx`、`podman-docker`、`containerd` 或 `runc` 等衝突套件，腳本會停止並保留
既有套件，請先評估既有工作負載再自行處理。若其他檔案已設定 Docker 官方倉庫，或
`docker.sources` 內容與腳本產生的設定不同，腳本也會停止並保留原設定，請人工處理。
腳本不會移除 Docker 資料，也不會合併或遷移自訂的 Docker 倉庫設定。重跑 apt 安裝時，
會將請求的套件更新到目前倉庫的候選版本，並非固定版本安裝。

### 步驟 5：登入帳號的 ssh-agent、zsh 提示列與 basecamp 資料目錄

`agent` 階段以登入帳號本人執行，只有安裝套件與變更登入 shell 時使用 sudo
（`setup-linux-cli.ps1` 執行時 sudo 已免密碼）；root 登入時只設定 root 的 agent。
支援 Ubuntu／Debian，需要 apt 與可用的套件倉庫。新建立的設定檔權限為 `600`。

傳入已存在於 `~/.ssh` 的私鑰檔名時，會在 agent 就緒後執行 `ssh-add ~/.ssh/檔名`，
加密私鑰可能提示輸入保護密語；載入失敗會回報錯誤並停止。省略檔名時只設定 agent，
不預載私鑰。`setup-linux-cli.ps1` 會傳入剛複製的私鑰檔名，並停用 agent forwarding，
讓私鑰加入 Linux 主機的 agent。

腳本建立共用的 `~/.ssh/basecamp-ssh-agent.sh`，並在 `.bashrc`、實際生效的 Bash
登入設定檔與標準 `~/.zshrc` 維護載入區塊，保留其餘內容，重跑不會累積區塊。
不會為了設定 agent 新建 `.bash_profile` 而遮蔽既有 `.profile`。自訂 Bash／Zsh
啟動檔與 `ZDOTDIR` 不會自動處理，可手動 source 此 POSIX hook；fish 不適用。

完成後重新登入，或在目前的互動 Bash／Zsh 執行：

```bash
. "$HOME/.ssh/basecamp-ssh-agent.sh"
```

hook 會沿用目前可用的 agent，包括尚未載入金鑰的 agent 與轉發 agent；沒有可用
agent 時，使用 `keychain --eval --quiet --noask` 啟動或重用同帳號的 agent。
它不掃描或預載 `~/.ssh` 的所有私鑰。即使沒有私鑰也能讓 agent 就緒，但不會
產生金鑰或提供對外認證；非互動命令不會透過此 hook 啟動 agent 或提示密語。

`~/.ssh/config` 檔尾的管理區塊以 `Host *` 設定 `AddKeysToAgent yes`。實際執行
Git／SSH、選到預設私鑰、既有 `IdentityFile` 或 `ssh -i` 指定的私鑰時，才按需
加入目前的 agent；加密私鑰首次使用可能提示密語，之後同一 agent 可重用。
agent 重啟或主機重開後須重新載入，並可能再次輸入密語。原有較早匹配的
`AddKeysToAgent no`／`confirm` 仍依 OpenSSH 規則優先；後續新增例外也應放在
管理區塊之前。[OpenSSH AddKeysToAgent 文件](https://man.openbsd.org/ssh_config#AddKeysToAgent)
說明完整載入行為，[keychain 官方文件](https://github.com/danielrobbins/keychain)說明 agent 管理。

若 Linux 帳號已有自訂檔名的私鑰，可在 `~/.ssh/config` 設定，例如：

```sshconfig
Host github.com
    IdentityFile ~/.ssh/work-key
    IdentitiesOnly yes
```

也可在 Linux 直接指定既有私鑰：

```bash
ssh -i ~/.ssh/work-key git@github.com
```

互動登入 hook 本身不會掃描或重新載入私鑰。agent 重啟後，可在 Linux 重新執行
`bash linux-cli/setup-linux-cli.sh agent 私鑰檔名`，或透過 `IdentityFile`／`ssh -i`
按需載入。Linux 主機與容器的 agent 分開管理；此 agent 設定不啟用 forwarding、
不新增 socket 掛載，也不修改 sshd 政策。

#### zsh、oh-my-zsh 與 Powerlevel10k

設定 agent 後，同一階段會以 apt 安裝 `zsh`，並以與容器相同的方式 clone
[oh-my-zsh](https://github.com/ohmyzsh/ohmyzsh) 至 `~/.oh-my-zsh`、
[Powerlevel10k](https://github.com/romkatv/powerlevel10k) 至
`~/.oh-my-zsh/custom/themes/powerlevel10k`。目錄已存在時視為已安裝，不會更新或覆寫；
需要更新時請自行在該目錄執行 `git pull`。

`~/.zshrc` 會維護 `basecamp-zsh-theme` 管理區塊，載入 oh-my-zsh、套用 Powerlevel10k
主題，並在 `~/.p10k.zsh` 存在時載入；其餘內容保留，重跑不會累積區塊。若原有
`~/.zshrc` 已自行載入 oh-my-zsh，請先移除重複部分。

登入帳號的預設 shell 會以 `chsh` 改為 zsh，Bash 設定檔保留不動。重新登入後，
`~/.p10k.zsh` 不存在時 Powerlevel10k 會自動啟動設定精靈，也可隨時執行
`p10k configure` 重新設定；此設定只屬於主機，與容器的 `P10K_CONFIG_DIR` 分開。
圖示需要連線端終端機使用 Nerd Font（如 MesloLGS NF），不需在主機安裝字型。

#### basecamp 資料目錄

最後建立 `container/linux/docker-compose.yml` 要求預先存在的 bind source：`~/basecamp` 下的
`ssh`、`workspaces/SourceCode`、`workspaces/Shared` 與 `backup` 內各設定目錄，以及
內容為 `{}` 的 `backup/.claude.json`。只補建缺少的項目，既有檔案與目錄保留不動；
新建項目由登入帳號擁有、僅擁有者可存取，因此登入帳號須為容器 `developer` 使用的
UID 1000。有傳入私鑰檔名時，會以 `600` 權限將私鑰複製到 `~/basecamp/ssh`，供容器內
keychain 與 Git SSH 使用；`~/.ssh/私鑰檔名.pub` 存在時也一併複製作為容器登入公鑰。
同名檔案已存在時保留原檔。
