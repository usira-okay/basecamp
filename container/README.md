# Basecamp Docker 前後端開發環境（container）

這是一個以 Docker Compose 管理的 Linux 開發 container（預設容器名稱為 `basecamp`），
預設登入使用者為 `developer`。它適合掛載多個前端與後端工作區，並提供 .NET、Node.js、
Rust/Tauri 與 Python 工具鏈。

## 已包含的工具

- .NET SDK 3.1、6、8、9、10，採 side-by-side 安裝。
- Rust stable、Cargo、`cargo tauri`、`git_worktree_copse`（`copse`）、rustfmt 與 clippy。
- `cargo-xwin` 0.23.1、clang、LLVM、lld 與 musl-tools；包含 Windows x64 MSVC 與 Linux x64 musl 的 Rust target。
- NVM、Node.js 22、24 與 26，預設 Node.js 26。
- Agent Client Protocol (ACP) CLI 工具：`@agentclientprotocol/codex-acp`（`codex-acp`）與 `@agentclientprotocol/claude-agent-acp`（`claude-agent-acp`）。
- AI CLI 工具：GitHub Copilot、Claude Code、Antigravity（`agy`）與 Codex。
- `uv`、Python 3、Git、GitHub CLI（`gh`）、k6、OpenSSH client/server。
- zsh、oh-my-zsh 與 Powerlevel10k；developer 的預設 login shell 是 zsh。
- developer 具備免密 sudo 與完整 root 權限。
- Tauri Linux CLI/build dependencies；不包含桌面 GUI 顯示轉送。

## 設定與啟動

Windows 與 Linux 主機使用各自的 Compose 與 `.env`，共用 `container/Dockerfile`、
`container/compose-entrypoint.sh`、`container/docker/` 以及上層共用的 `shared/` 設定。
兩平台都執行 Ubuntu 24.04 的 `linux/amd64` 容器；Windows 請使用 Docker Desktop 的 Linux
containers，Linux 請使用 x86-64 主機上的 rootful Docker Engine 與 Compose v2。

```text
shared/
  global-instructions.md
  ai-skills.json
windows-gui/
linux-gui/
linux-cli/
container/
  Dockerfile
  compose-entrypoint.sh
  docker/
  windows/
    docker-compose.yml
    docker-compose.override.yml.example
    .env.example
  linux/
    docker-compose.yml
    docker-compose.override.yml.example
    .env.example
```

兩份 Compose 都只拉取 image，不包含 `build`。若需自行建置，請在 `container` 目錄執行
`docker build --platform linux/amd64 -t <映像名稱> .`，或使用下方發布腳本。

### Windows 主機

請在 PowerShell 切換到專案的 `container\windows` 目錄，建立 `.env` 並填入 `HOST_SSH_DIR`
與 `DOCKERHUB_USERNAME` 等設定：

```powershell
Set-Location C:\SourceCode\basecamp\container\windows
Copy-Item .env.example .env
notepad .env
```

Windows 預設工作區如下，可在 `windows/.env` 修改：

```text
C:/SourceCode -> /workspace/SourceCode
C:/Shared     -> /workspace/Shared
```

若需要掛載公司專案或其他額外工作區（例如 `C:/Work -> /workspace/Work`），請將同目錄的
`docker-compose.override.yml.example` 複製為 `docker-compose.override.yml`（已被 `.gitignore`
排除）並調整路徑，Docker Compose 會在執行時自動合併。

`HOST_SSH_DIR` 為必填，必須指向已存在且包含可登入 `.pub` 公鑰的主機目錄；
`CLAUDE_JSON` 必須是已存在的 JSON 檔案，這兩個來源缺少時 Compose 會停止，不會自動建立成目錄。
使用預設 `CLAUDE_JSON` 路徑時，可先建立空白設定，已有檔案則保留：

```powershell
New-Item -ItemType Directory -Path C:\basecamp\backup -Force | Out-Null
if (-not (Test-Path -LiteralPath C:\basecamp\backup\.claude.json)) {
    Set-Content -LiteralPath C:\basecamp\backup\.claude.json -Value '{}' -Encoding ascii
}
```

其餘 Windows 工作區與工具設定目錄允許 Compose 自動建立。Docker Desktop 必須可
存取這些目錄；若修改 `.env`（例如需要沿用舊環境路徑），請改用對應的來源路徑準備檔案。

在 `container\windows` 目錄拉取並啟動：

```powershell
docker compose pull
docker compose up -d
docker compose ps
```

### Linux 主機

先安裝 rootful Docker Engine 與 Compose v2：
- 純終端無頭 Ubuntu／Debian 主機準備方式見 [Linux 純終端主機設定](../linux-cli/README.md)。該目錄的 `setup-linux-cli.ps1` 透過 SSH 執行 `setup-linux-cli.sh`，設定主機 SSH、sudo、時區、安裝 Git／Docker，並設定登入帳號的 ssh-agent 與 `~/basecamp` 預設掛載目錄。
- Ubuntu Desktop 26.04 圖形化工作站準備方式見 [Linux GUI 工作站佈建](../linux-gui/README.md)，其 `1-system.sh` 同樣會安裝原生 Docker Engine 並建立 `~/basecamp` 預設掛載目錄。

主機準備腳本不會部署或啟動 Compose。`setup-linux-cli.ps1` 的主機時區可透過 PowerShell 的 `-TimeZone` 指定，省略時取本機非空的 `TZ` 環境變數，
否則使用 `Asia/Taipei`；容器 `.env` 的 `TZ` 仍須另行設定，不會自動套用到主機。

將專案 checkout 或複製到 Linux 主機，至少保留 `shared/`、`container/linux/` 與
`container/docker/` 相對結構。映像本身不包含這些外部啟動設定，不能只下載 image。
接著於專案根目錄執行：

```bash
cd container/linux
cp .env.example .env
chmod 600 .env
${EDITOR:-vi} .env
```

Linux 預設工作區同樣掛載 `SourceCode` 與 `Shared`；如需額外工作區，可將
`docker-compose.override.yml.example` 複製為 `docker-compose.override.yml` 並事先建立對應主機目錄。

`container/linux/.env` 的工作區、SSH 與 backup 預設位於 `~/basecamp`，`~` 由 Compose
展開為**執行 `docker compose` 的帳號**的家目錄，因此請以登入帳號本人執行、不要加
sudo（sudo 會將家目錄換成 `/root`）。所有 bind source 都必須提前存在；單一檔案
`CLAUDE_JSON` 缺少時也會直接停止。

`bash linux-cli/setup-linux-cli.sh agent`（或 `bash linux-gui/1-system.sh`）會建立所有預設目錄，以及內容為 `{}`
的 `.claude.json`；既有檔案與目錄保留不動。若更改 `.env` 路徑，請依實際位置與
權限自行準備。

映像中的 `developer` 固定使用 UID/GID `1000:1000`，不會依主機帳號動態變更。
可寫工作區與 backup 必須讓 UID 1000 透過擁有者、群組或 ACL 取得讀寫與目錄
存取權；若沿用其他帳號擁有的資料，請由主機管理員設定適當群組或 ACL。
啟動時會檢查存取權並回報來源目錄，不會替工作區放寬權限或遞迴改擁有者。
LazyProcess 的資料根目錄另有私有目錄要求，會在啟動時初始化為
`developer:developer` 與 `0700`，詳見下方工具設定持久化說明。

把要登入容器的**客戶端公鑰**存成 `HOST_SSH_DIR` 內的 `.pub` 檔。`agent` 階段有傳入私鑰
檔名時，會將 `~/.ssh/私鑰檔名` 與對應的 `.pub` 複製到 `~/basecamp/ssh`（同名檔案已
存在時保留原檔），私鑰供容器內 Git SSH 使用（可於 `.env` 設定 `GIT_SSH_KEY_NAME` 對齊檔名）；
其他公鑰請自行放入，例如：

```bash
install -m 0644 /path/to/client-key.pub ~/basecamp/ssh/client-key.pub
```

只設定 Linux 主機的 `~/.ssh/authorized_keys` 不足以設定容器登入。容器登入仍由客戶端
使用其私鑰；只有容器內需要對外使用 Git SSH 時，才另外提供對應私鑰與
`known_hosts`，並妥善限制來源檔案權限。

`DOCKER_SOCK` 預設 `/var/run/docker.sock`，必須是已啟動之 rootful Docker 的
socket；可指定另一個已存在的來源，容器內仍掛到 `/var/run/docker.sock`。
入口腳本會讓 developer 加入該 socket GID 的群組，不會對主機 socket 執行
`chmod 666`。本設定不涵蓋 rootless Docker 或 ARM 主機。

於 `container/linux` 目錄啟動，並在主機防火牆／雲端安全群組允許 `SSH_PORT`（預設 TCP 2223）：

```bash
docker compose pull
docker compose up -d
docker compose ps
```

兩平台使用相同的 project name（`basecamp`）與 container name（`basecamp`），不能在同一個 Docker daemon
同時啟動兩份設定。下列容器操作範例請在所選平台目錄（`container/windows` 或 `container/linux`）執行。

### 選填 Git 身分、SSH 金鑰映射與私有 NuGet 來源

容器入口腳本不包含任何硬編碼的個人信箱、SSH 金鑰檔名或私有套件庫網址；所有個人化與公司環境設定均於所選平台的 `.env` 按需填寫，**留空則自動略過**：

| `.env` 變數 | 說明 |
| --- | --- |
| `GIT_USER_NAME`、`GIT_USER_EMAIL` | 設定容器內全域 `~/.gitconfig` 的 `user.name` 與 `user.email` |
| `GIT_SSH_KEY_NAME` | 對應 `HOST_SSH_DIR` 內的私鑰檔名（不含路徑）；設定後自動建立 `~/.ssh/config` 將 `github.com` 指向 `~/.ssh/<檔名>` |
| `GIT_WORK_DIR` | 工作區容器內路徑（例如搭配 `docker-compose.override.yml` 掛載的 `/workspace/Work`）；設定後透過 Git `includeIf` 對該目錄套用 `~/.gitconfig-work` |
| `GIT_WORK_USER_NAME`、`GIT_WORK_USER_EMAIL` | 寫入 `~/.gitconfig-work` 的工作專用 Git 身分 |
| `GIT_WORK_SSH_KEY_NAME` | 工作專用私鑰檔名；設定後於 `~/.gitconfig-work` 指定 `ssh -F ~/.ssh/config-work` 並自動產生 `~/.ssh/config-work` |
| `GIT_WORK_SSH_HOSTS` | 寫入 `~/.ssh/config-work` 的 SSH Host 清單，以逗號或空白分隔（如 `github.com,gitlab.example.com,bitbucket.org`；未填預設為 `github.com`） |
| `PRIVATE_NUGET_SOURCES` | 私有 NuGet 套件來源清單，多筆以分號 `;` 分隔 `Name=URL`（如 `Corp.Feed=https://nuget.example.com/v3/index.json`） |
| `NUGET_USERNAME`、`NUGET_PASSWORD` | 註冊 `PRIVATE_NUGET_SOURCES` 時的選填驗證帳密（須成對提供，無須驗證的來源可皆留空） |

> 私鑰檔名不得包含路徑字元或使用 `config`、`authorized_keys` 等 OpenSSH 保留名稱；`GIT_SSH_KEY_NAME` 未設定時，若 `HOST_SSH_DIR` 原本已包含自訂 `config` 檔，入口腳本會保留該複本不覆寫。

### 工具設定持久化

Copilot、Codex、Claude、Gemini、GitHub CLI（`gh`）、busyprocess 與 lazyprocess 的設定目錄
會以可讀寫方式整個掛載並持久化到 `backup` 目錄。除了 `CLAUDE_JSON` 對應單一檔案
外，其餘皆為整個目錄掛載，因此該工具目錄下所有未列出的 cache、session、log
等內容也都會一併持久化，並非只有設定與登入檔：

```text
backup/.config/gh          -> /home/developer/.config/gh
backup/.config/busyprocess -> /home/developer/.config/busyprocess
backup/.config/lazyprocess -> /home/developer/.config/lazyprocess
backup/.copilot            -> /home/developer/.copilot
backup/.codex              -> /home/developer/.codex
backup/.claude             -> /home/developer/.claude
backup/.claude.json        -> /home/developer/.claude.json
backup/.gemini             -> /home/developer/.gemini
backup/.agents             -> /home/developer/.agents
```

`.agents` 是 `skills` CLI（`npx skills`）依 `shared/ai-skills.json` 安裝 skill 實際存放內容的中央目錄，
供各 AI agent 的 skill symlink 指向，同樣會保留 cache 等未列出內容。
其中 Antigravity CLI 會在每次容器啟動時自動將 `.agents/skills` 完整實體複製至 `.gemini/antigravity-cli/skills`（並清空舊內容覆蓋），以確保在 Windows bind mount 環境下的可用性。

如需調整位置，請在所選平台的 `.env` 修改 `GH_CONFIG_FILE`、`busyprocess_CONFIG_FILE`、
`LAZYPROCESS_CONFIG_DIR`、`COPILOT_CONFIG_FILE`、`CODEX_CONFIG_FILE`、`CLAUDE_SETTINGS_FILE`、
`CLAUDE_JSON`、`GEMINI_CONFIG_FILE` 或 `AGENTS_SKILLS_DIR`；Windows 預設位於
`C:/basecamp/backup`，Linux 預設位於 `~/basecamp/backup`。
這些目錄與檔案會由 Compose 整個持久化，其中可能包含登入憑證、cache、session、
log 等敏感或私有資訊，因此都不應提交到版本控制。

LazyProcess 部署與啟動時要求資料目錄由 `developer` 擁有且權限為 `0700`。
Windows 掛載來源可能顯示為 `root:root / 0777`，雖然可讀寫，`developer` 仍無法
執行 `chmod`。容器啟動時會透過既有 sudo 機制，只修正
`/home/developer/.config/lazyprocess` 根目錄的擁有者與權限，並驗證設定結果；
既有子目錄、檔案與內容保持原狀。這項設定會作用於主機掛載來源；若根目錄是
符號連結，或檔案系統無法保存所需擁有者與權限，啟動會立即回報錯誤。

> `busyprocess_CONFIG_FILE` 用於掛載 busyprocess（一款 AI CLI 工具）的設定目錄；
> 提醒：此變數命名沒有採用其餘變數的全大寫風格，為避免影響既有設定習慣，保留原變數名。

Compose 會依照所選平台 `.env` 中的 `DOCKERHUB_USERNAME`、
`DOCKERHUB_REPOSITORY` 與 `DOCKERHUB_TAG` 使用 image；`DOCKERHUB_TAG` 未設定時
預設為 `latest`。服務設定了 `pull_policy: always`，因此執行
`docker compose up -d` 時也會檢查 Docker Hub 上的最新 image。

## 發布到 Docker Hub

### GitHub Actions 自動發布（已停用）

根目錄 `.github/workflows/publish-docker.yml` 的發布 job 已以 `if: false` 停用，推送 Git
tag 不會再發布 image。若要重新啟用，請把該行改回檔案註解所記的 `${{ !github.event.deleted }}`，
並確認 `dockerhub` Environment 設有 `DOCKERHUB_USERNAME`、`DOCKERHUB_REPOSITORY` 與 `DOCKERHUB_TOKEN`。

### 從本機發布

請先在 Docker Hub 建立對應的 repository，並建立對該 repository 具寫入權限的
access token。在所選平台的 `.env`（Windows 為 `container/windows/.env`，Linux 為
`container/linux/.env`）設定：

```dotenv
DOCKERHUB_USERNAME=YOUR_DOCKERHUB_USERNAME
DOCKERHUB_REPOSITORY=basecamp
DOCKERHUB_TAG=latest
DOCKERHUB_TOKEN=YOUR_DOCKERHUB_ACCESS_TOKEN
```

兩支腳本功能相同：以 `container/Dockerfile` 建置 `linux/amd64` image，登入後推送。
Windows 使用 `publish-docker.ps1`，預設讀取 `windows/.env`；Linux／macOS／Git Bash
使用 `publish-docker.sh`，預設讀取 `linux/.env`。請切換至 **`container` 目錄**執行：

```powershell
Set-Location C:\SourceCode\basecamp\container
.\publish-docker.ps1
.\publish-docker.ps1 -Tag 1.0.0 -AlsoTagLatest
.\publish-docker.ps1 -EnvFile .\linux\.env -Tag 1.0.0
.\publish-docker.ps1 -ShowLatest
```

```bash
cd container
bash publish-docker.sh
bash publish-docker.sh --tag 1.0.0 --also-tag-latest
bash publish-docker.sh --env-file ./windows/.env --tag 1.0.0
bash publish-docker.sh --show-latest
```

| `.ps1` 參數 | `.sh` 參數 | 說明 |
| --- | --- | --- |
| `-Username` | `--username` | 覆寫 `DOCKERHUB_USERNAME` |
| `-Repository` | `--repository` | 覆寫 `DOCKERHUB_REPOSITORY` |
| `-Tag` | `--tag` | 覆寫 `DOCKERHUB_TAG`，都未設定時為 `latest` |
| `-AlsoTagLatest` | `--also-tag-latest` | 發布指定版本後，同步將 `latest` 指向同一個 image |
| `-SkipLogin` | `--skip-login` | 略過 `docker login`（已登入時使用） |
| `-EnvFile` | `--env-file` | 指定設定檔 |
| `-ShowLatest` | `--show-latest` | 只查詢 Docker Hub 最新版本後結束，不登入、不建置、不推送 |

`-ShowLatest`／`--show-latest` 用來決定下一個版本號：它依 Docker Hub 記錄的推送時間，
顯示最近推送的版本 tag（排除 `latest`），例如 `Docker Hub 最新版本：user/basecamp:1.0.3`；
只需 `DOCKERHUB_USERNAME` 與 `DOCKERHUB_REPOSITORY`，不需要 token 或 docker CLI（`.sh`
需要 `curl`）。此功能只支援公開 repository。

別人即可使用以下命令下載公開 image：

```bash
docker pull YOUR_DOCKERHUB_USERNAME/basecamp:latest
```

`DOCKER_ACCESS_TOKEN` 仍可作為 `DOCKERHUB_TOKEN` 的相容名稱使用。token 只會透過
`docker login --password-stdin` 傳入，不會放在 image tag 或命令列參數中；請勿提交 `.env`。

`container/docker` 與上層 `shared` 資料夾會由 Compose 唯讀掛載到 container（`/mnt/docker-config` 與 `/mnt/shared-config`），啟動時再複製到
`/home/developer/.zshrc`、`/home/developer/.zprofile`、
`/etc/ssh/sshd_config`、`/usr/local/bin/entrypoint.sh`，以及
`shared/global-instructions.md` 對應的以下四個檔案：
`/home/developer/.copilot/copilot-instructions.md`、
`/home/developer/.claude/CLAUDE.md`、`/home/developer/.codex/AGENTS.md`
與 `/home/developer/.gemini/GEMINI.md`，並自動處理 Windows 換行格式。
這四份檔案內容永遠與 `shared/global-instructions.md` 相同，請改為編輯來源檔案，
不要直接修改容器內的複本，否則下次重啟會被覆寫。
因此修改 `container/docker/` 或 `shared/` 內的檔案不需要重新 build image；在所選平台目錄執行以下命令即可重新載入：

```powershell
docker compose restart dev
```

服務會將主機的 TCP `2223` 映射到 container 的 SSH port `22`。

## SSH 登入

container 啟動時會把所選平台 `.env` 的 `HOST_SSH_DIR` 唯讀掛載到 `/mnt/host-ssh`，再將
需要的檔案複製到 developer 專用的 `/home/developer/.ssh`。主機來源不會被
修改，也不會被寫入 image layer。

所有掛載目錄中符合 `*.pub` 的檔案都會被加入 developer 的
`authorized_keys`。請使用與其中一個公鑰相對應的私鑰：

```powershell
ssh -p 2223 -i "$env:USERPROFILE\.ssh\id_ed25519" developer@localhost
```

如果 SSH server 跑在另一台主機，將 `localhost` 改成該主機的名稱或 IP，
並確認主機防火牆允許 TCP `2223`。服務刻意停用密碼登入、keyboard
interactive 登入與 root SSH 登入。

每次 developer 開啟互動式 zsh 時，若 `~/.ssh/config` 或 `~/.ssh/config-*` 有指定存在的
`IdentityFile`，會由 `keychain` 啟動或重用 container 內的 `ssh-agent` 並自動載入私鑰
（非互動 `zsh -lc` 僅由 `.zprofile` 設定工具鏈 `PATH` 與按需 `nvm`，不載入互動式外掛與 `keychain`）。例如：

```powershell
docker compose exec dev zsh
```

首次使用 Powerlevel10k 時，可在 container 內執行互動式設定：

```powershell
docker compose exec dev zsh -ic 'p10k configure'
```

設定會直接儲存在主機 `P10K_CONFIG_DIR` 下的 `p10k.zsh`，因此重新啟動、重建或刪除
container 都會保留。Windows 預設為 `C:/basecamp/backup/powerlevel10k`，Linux
預設為 `~/basecamp/backup/powerlevel10k`，可在各平台 `.env` 修改。

若終端機顯示圖示異常，請在主機終端機安裝並使用 Nerd Font（例如 Maple Mono NF CN 或 MesloLGS NF），再重新連線至 container。

## 檢查工具鏈

```powershell
docker compose exec dev zsh -lc 'id; sudo -n id -u; dotnet --list-sdks; node --version; nvm ls; rustc --version; cargo tauri --version; copse --version; uv --version; agy --version; codex-acp --version; claude-agent-acp --version; zsh --version'
```

Node.js 預設為 26；需要切換版本時可在 zsh 中執行：

```zsh
nvm use 22
nvm use 24
nvm use 26
```

## Windows 與 musl 交叉編譯

在容器內檢查工具與已安裝的 Rust target：

```bash
cargo xwin --version
rustup target list --installed
clang --version
command -v llvm-lib
lld-link --version
musl-gcc --version
```

在 Rust 專案目錄建置 Windows x64 MSVC 產物，或供封裝流程使用的 Linux x64 musl 產物：

```bash
cargo xwin build --release --target x86_64-pc-windows-msvc
cargo build --release --target x86_64-unknown-linux-musl
```

`cargo-xwin` 首次建置會下載 Microsoft SDK／CRT，後續重用 `~/.cache/cargo-xwin`。
映像不預載 SDK；若要跨容器重建重用下載內容，須自行保存此快取目錄。

交叉編譯成功僅代表產物可連結；Windows 執行、終端互動與平台行為仍須於原生
Windows x64 驗收。

## Tauri 範圍

此環境支援 Rust/Tauri 專案的 CLI、依賴安裝、測試與建置。它沒有設定
Windows WSLg、X server、Wayland 或其他桌面顯示轉送，因此不保證能在 container
內直接開啟 Tauri GUI。

## .NET 3.1 注意事項

.NET 3.1 與 6.0 已停止支援。本 image 保留這些 SDK，優先支援舊專案的
restore/build；.NET 3.1 應用程式執行時可能需要已停止維護的 native
library 或相容性 image。請以實際專案的 `dotnet restore`、`dotnet build`
與 runtime 測試結果為準，不要把 SDK 可列出視為 legacy runtime 完整相容。

若專案需要固定 SDK，請在專案中使用 `global.json`，不要依賴容器中最新 SDK
的預設選擇。

## 停止與清理

```powershell
docker compose down
```

若只刪除 container，主機上的 `.ssh`、`backup` 與工作區檔案不會被刪除。重新建立
container 時，SSH 執行時副本會再次由唯讀來源產生。

## 安全邊界

- 不要把 `.env`、`docker-compose.override.yml`、私鑰或 `.ssh` 目錄提交到版本控制。
- `developer` 擁有完整 root 與免密 sudo；這是開發用途 container，不是多租戶
  隔離環境。容器掛載了 host 的 `/var/run/docker.sock`，container 內操作
  Docker 等同直接操作 host 的 Docker daemon（等同 host root 權限），與此
  定位一致。
- 所有 `*.pub` 都被視為可登入金鑰。若目錄中有不應用於 container 登入的公鑰，
  請先移除、分離金鑰目錄，或將啟動腳本改成明確 allowlist。
- Windows 的 Docker Desktop 必須允許存取 SSH、backup 與工作區路徑；Linux
  主機須自行準備 UID 1000 可讀寫的工作區與 backup，容器不會代為開放所有人權限。
