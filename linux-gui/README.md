# Linux GUI 工作站佈建（linux-gui）

針對 **Ubuntu Desktop 26.04 LTS**（GNOME Wayland 桌面）設計的獨立圖形化開發工作站佈建流程。與純終端無頭主機流程（[`../linux-cli/`](../linux-cli/)）彼此獨立、互不依賴，對齊 [`../windows-gui/`](../windows-gui/) 提供完整的桌面環境微調、Fcitx5 新酷音輸入法、原生 Docker Engine、GUI 桌面應用程式、本機多語言開發工具鏈、Zsh／Powerlevel10k 個人環境與可選的本機 AI CLI 設定。

## 支援範圍

- **Ubuntu Desktop 26.04 LTS（`amd64` / `x86_64`，預設純 Wayland GNOME 桌面）**，登入帳號具備 `sudo` 權限及網路連線。
- 請在**桌面圖形登入工作階段的終端機**中，以**一般登入帳號本人**直接執行各階段腳本，**切勿對整支腳本冠上 `sudo`**（確保 `$HOME`、`gsettings` 使用者 D-Bus 工作階段與個人設定寫入目前帳號；需系統權限的步驟會於腳本內部自動呼叫 `sudo`）。
- 外部套件下載或安裝失敗時會立即回報錯誤並停止，**不會自動改用其他套件管理器重試**；已完成的受管區塊與安裝項目具備冪等保護，修正原因後可安全重跑該階段。

## 開始使用

1. 在專案目錄將 `config.example.env` 複製為 `config.env`，填寫 Git 名稱、電子郵件及選填設定（`config.env` 已由 `.gitignore` 排除）：

   ```bash
   cp linux-gui/config.example.env linux-gui/config.env
   ${EDITOR:-nano} linux-gui/config.env
   ```

2. 開啟桌面終端機（預設為 Ptyxis），依序執行三個主階段：

   ```bash
   bash linux-gui/1-system.sh
   bash linux-gui/2-apps.sh
   bash linux-gui/3-dev.sh
   ```

3. 依個人需求執行 `optional/` 下的可選腳本（例如安裝本機 AI CLI 與同步全域規範）：

   ```bash
   bash linux-gui/optional/setup-ai-environment.sh
   ```

4. 全部完成後**登出桌面或重新啟動電腦**，讓 `docker`／`nordvpn` 群組權限、Fcitx5 Wayland 環境變數（`/etc/environment`）、GNOME 桌面工具鏈 `PATH`（`~/.config/environment.d/90-basecamp-path.conf`）與預設登入 Shell（`zsh`）完整生效。

## 各階段工作

| 腳本 | 工作 | 權限 |
| --- | --- | --- |
| `1-system.sh` | 時區、系統與原生編譯工具（`build-essential`／`clang`／`lld`）、Flathub、原生 Docker Engine、Fcitx5 新酷音、Maple Mono NF CN 字型、Ptyxis 與 GNOME 快捷鍵、`~/basecamp` 容器掛載目錄 | 一般帳號執行（內部按需 `sudo`） |
| `2-apps.sh` | 官方 APT 儲存庫應用、Flathub 桌面 GUI 應用、GitHub Releases `.deb` 應用與 Snap 補齊應用 | 一般帳號執行（內部按需 `sudo`） |
| `3-dev.sh` | `fnm`（預設 LTS Node.js）、`uv`（預設 Python）、`rustup`／`copse`、`lazygit`、`.NET SDK 10 & 11`、`dotnet-ef`、Git 全域設定、`keychain` SSH Agent、Zsh／Oh My Zsh／Powerlevel10k／`fzf` 與個人快捷函式 | 一般帳號執行（內部按需 `sudo`） |

`common.sh` 為內部共用環境檢查、受管區塊原子寫入與 GitHub Release 解析函式庫，無須單獨執行。

## 套件來源與 Windows 軟體對照

採用「**官方 APT 儲存庫 + Flatpak（Flathub）**」雙軌為主；未提供 APT 儲存庫且未上架 Flathub 的跨平台軟體，分別以官方 GitHub Releases `.deb` 或官方 Snap 套件補齊：

| 類別／用途 | Linux 安裝套件 | 安裝來源 | 對照 `windows-gui` 項目 |
| --- | --- | --- | --- |
| 容器引擎 | `docker-ce`、`docker-compose-plugin`、`docker-buildx-plugin` | Docker 官方 APT | 取代 `Docker.DockerDesktop` 與 WSL2／Hyper-V（零 VM 損耗） |
| 原生編譯工具鏈 | `build-essential`、`clang`、`lld`、`pkg-config`、`libssl-dev` | Ubuntu APT | 取代 `Microsoft.VisualStudio.BuildTools` |
| 繁中注音輸入法 | `fcitx5`、`fcitx5-chewing`（預設美式英文＋新酷音） | Ubuntu APT | 取代華碩輸入法 |
| 瀏覽器／編輯器 | `google-chrome-stable`、`code`（VS Code） | Google／Microsoft 官方 APT | `Google.Chrome`、`Microsoft.VisualStudioCode` |
| Git／GitHub／VPN | `git`、`gh`、`nordvpn` | Ubuntu／GitHub／NordVPN 官方 APT | `Git.Git`、`GitHub.Cli`、`NordSecurity.NordVPN` |
| 多媒體／JDK／繪圖 | `ffmpeg`、`yt-dlp`、`openjdk-25-jdk`、`graphviz`、`7zip` | Ubuntu APT | `Gyan.FFmpeg`、`yt-dlp`、`Microsoft.OpenJDK.25`、`Graphviz`、`7zip` |
| .NET 開發 | `dotnet-sdk-10.0`、`dotnet-sdk-11.0`、`dotnet-ef` | Ubuntu APT + `ppa:dotnet/backports` | `Microsoft.DotNet.SDK.10` / `11`、`dotnet-ef` |
| 多語言版本與工具 | `fnm`、`uv`、`rustup`、`git_worktree_copse`、`lazygit` | 官方安裝器／Cargo／GitHub Release | `Schniz.fnm`、`astral-sh.uv`、`Rustlang.Rustup`、`copse` |
| 跨平台桌面應用 | `Bruno`、`DBeaver`、`Obsidian`、`Slack`、`Discord`、`Steam`、`OBS Studio`、`VLC` | Flatpak（Flathub） | 同名跨平台桌面軟體 |
| 開發輔助與 C# 剪貼簿 | `devtoys`（DevToys 2.0）、`netpad`（NetPad） | GitHub Releases 官方 `.deb` | `DevToys`、取代 `LINQPad 8` |
| 密碼與 Redis 管理 | `nordpass`、`another-redis-desktop-manager`（自動連結 `ssh-keys`） | Snap 官方套件 | `NordSecurity.NordPass`、`AnotherRedisDesktopManager` |
| 系統監控（GUI／TUI） | `Mission Center` + `btop`、`nvtop`、`lm-sensors` | Flathub + Ubuntu APT | 取代 `Ray-lea.Argus` |
| 截圖標註／螢幕錄製 | `Gradia`、`Kooha` | Flatpak（Flathub，Wayland 原生） | 取代 `ShareX`、`ScreenToGif` |
| 遠端連線／影片剪輯／Git GUI | `Remmina`、`Kdenlive`、`Gittyup` | Flatpak（Flathub） | 取代 `mRemoteNG`、`OpenShot`、`Fork` |

### 在 Linux 免額外安裝或採系統原生整合的項目

- **Coreutils / WinSCP / Google Drive**：系統已內建 GNU Coreutils；GNOME 檔案管理員（Nautilus）可直接於路徑列輸入 `sftp://user@host` 掛載遠端主機（取代 WinSCP），並可於「設定 → 線上帳號（GNOME Online Accounts）」登入 Google 帳號直接掛載 Google Drive。
- **PowerToys / Windows Terminal**：終端機直接使用 Ubuntu 26.04 預設 GPU 加速、容器感知的 **Ptyxis**（自動套用 `Maple Mono NF CN` 字型）；視窗管理與快速搜尋由 GNOME Overview 原生提供。
- **LINE 桌面版**：官方未提供 Linux 原生版且 Chrome 擴充版已停用；如需於電腦端使用，建議透過 KVM／QEMU Windows 虛擬機或行動端次要裝置處理，避免使用有封號風險的非官方第三方客戶端。

## 個人環境與 Zsh Profile

第 3 階段會將登入 Shell 設為 `zsh`，安裝 Oh My Zsh、Powerlevel10k、`zsh-autosuggestions` 與 `fzf`，並於 `~/.zshrc`、`~/.zprofile`、`~/.profile` 與 `~/.config/environment.d/90-basecamp-path.conf` 寫入受管區塊（重跑不會重複追加），讓終端機與桌面圖形啟動的 VS Code 皆能直接讀取 `fnm` 預設 Node.js、`dotnet-ef`、`cargo` 與 `~/.local/bin`。

`~/.zshrc` 內建與 `windows-gui` 及開發容器對齊的快捷指令：

| 指令 | 用途 |
| --- | --- |
| `de <container> [shell]` | 進入指定 Docker 容器的互動式 Shell（預設 `zsh`） |
| `d` | 切換至目前使用者的 XDG 桌面目錄 |
| `wt` | 執行 `copse` 管理 Git worktree 並依 `COPSE_CD:` 自動切換目錄 |
| `c` / `a` / `cc` / `co` | 以個人偏好旗標快速啟動 Copilot、Antigravity、Claude Code、Codex |

## GNOME 全域快捷鍵

第 1 階段會於 GNOME `custom-keybindings` 設定以下快捷鍵（保留使用者既有的其他自訂快捷鍵）：

| 快捷鍵 | 動作 |
| --- | --- |
| `Ctrl + Super + Alt + A` | 取消排程中的 10 秒關機或重新啟動 |
| `Ctrl + Super + Alt + R` | 10 秒後重新啟動系統 |
| `Ctrl + Super + Alt + S` | 10 秒後關閉系統 |
| `Super + Alt + X` | 開啟新 Ptyxis 視窗並進入 `basecamp` 開發容器 |
| `Super + Alt + C` | 開啟新 Ptyxis 終端機視窗 |
| `Super + Alt + V` | 開啟新 VS Code 視窗 |

## 設定檔（`config.env`）

| 變數 | 用途 |
| --- | --- |
| `GIT_NAME`、`GIT_EMAIL` | 第 3 階段必填，設定全域 Git 使用者名稱與電子郵件 |
| `TIME_ZONE` | 第 1 階段選填，主機時區（預設 `Asia/Taipei`） |
| `SSH_KEY_SOURCE` | `optional/setup-ssh.sh` 使用的本機 SSH 金鑰來源資料夾 |
| `DESKTOP_PATH` | `optional/set-desktop-dir.sh` 使用的自訂桌面路徑（須為已存在目錄） |
| `PRIVATE_NUGET_SOURCES`、`NUGET_USERNAME`、`NUGET_PASSWORD` | 第 3 階段選填，註冊私有 NuGet 來源（格式 `Name=URL`，多筆以 `;` 分隔） |

## 可選腳本（`optional/`）

完成主流程後，可依需求單獨執行：

| 腳本 | 工作 |
| --- | --- |
| `optional/setup-ai-environment.sh` | 安裝 Claude Code、Codex、GitHub Copilot、Antigravity，依 `../shared/ai-skills.json` 安裝全域 Skills，並將 `../shared/global-instructions.md` 同步至四款 CLI 的全域指令檔 |
| `optional/setup-ssh.sh` | 從 `SSH_KEY_SOURCE` 匯入 OpenSSH／PEM 私鑰（與同名 `.pub`）至 `~/.ssh` 及 `~/basecamp/ssh`，並載入 `keychain`／`ssh-agent` |
| `optional/change-cursors.sh` | 套用深色游標主題（預設安裝 APT `Bibata-Modern-Classic`，亦支援 `--theme numix` 套用上游 `Numix-Cursor`）並同步授權 Flatpak 讀取 |
| `optional/set-desktop-dir.sh` | 將目前使用者的 `XDG_DESKTOP_DIR` 更新為 `config.env` 的 `DESKTOP_PATH` |
| `optional/change-remote-port.sh` | 修改 GNOME Remote Desktop 的 RDP 連接埠（支援 `--port <1-65535>` 或互動輸入）並同步更新 UFW 的 `Basecamp-RDP` TCP／UDP 規則 |
