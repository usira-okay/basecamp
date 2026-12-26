# basecamp 專案規範

本文件僅規範 `basecamp` 儲存庫本身的開發與維護。若規則與系統／工具全域指令衝突，**本專案檔案規範優先適用**。

> **注意檔案分工**：根目錄 `AGENTS.md` 專屬於 `basecamp` 儲存庫本身；供 Windows GUI 工作站（[windows-gui/Optional/Setup AI Environment.ps1](./windows-gui/Optional/Setup%20AI%20Environment.ps1)）、Linux GUI 工作站（[linux-gui/optional/setup-ai-environment.sh](./linux-gui/optional/setup-ai-environment.sh)）與開發容器（[container/docker/entrypoint.sh](./container/docker/entrypoint.sh)）同步至各 AI CLI 家目錄的全域開發規範範本位於 [shared/global-instructions.md](./shared/global-instructions.md)，AI Skills 來源清單則位於 [shared/ai-skills.json](./shared/ai-skills.json)，修改時切勿混淆職責。

## 專案結構與跨模組連動

- **`shared/`（跨平台單一真實來源）**：維護 `global-instructions.md` 與 `ai-skills.json`。宿主機腳本直接以相對路徑讀取；容器則由雙平台 `docker-compose.yml` 唯讀掛載至 `/mnt/shared-config`，重啟容器即可生效，無須重建映像。
- **`windows-gui/`（Windows GUI 工作站裸機佈建）**：
  - 主佈建流程：`0 - Set ExecutionPolicy - 手動執行.ps1` 至 `5 - Other Install And Settings.ps1`。
  - 內部共用模組：`Common.ps1`、`Test-Admin.ps1`、`ScriptHelpers.ps1`、`TerminalSettings.ps1`。
  - 可選腳本與資源：`Optional/*.ps1`、`config.example.ps1`（本機複製為不進版控的 `config.ps1`）、`Winget Package/Tools.json`、`AutoHotKey/autohotkey.ahk`、`Cursors/`。
- **`linux-gui/`（Ubuntu Desktop 26.04 GUI 工作站獨立佈建）**：
  - 與 `linux-cli/` 彼此獨立、可單獨執行；主佈建流程為 `1-system.sh`、`2-apps.sh`、`3-dev.sh`（共用 `common.sh`）。
  - 設定範本與可選腳本：`config.example.env`（本機複製為不進版控的 `config.env`）與 `optional/*.sh`（`setup-ai-environment.sh`、`setup-ssh.sh`、`change-cursors.sh`、`set-desktop-dir.sh`、`change-remote-port.sh`）。
- **`linux-cli/`（Linux 純終端無頭主機初始化）**：提供從 Windows 遠端引導的 `setup-linux-cli.ps1` 與在 Ubuntu／Debian 執行的 `setup-linux-cli.sh`（建立 SSH 公鑰登入政策、免密 sudo、Docker Engine、zsh／Powerlevel10k 與 `~/basecamp` 預設掛載目錄；內部寫入主機的管理區塊標記維持 `# BEGIN configure-ssh-key-only`、`# BEGIN basecamp-*` 以相容既有主機）。
- **`container/`（跨平台 Docker 開發容器）**：
  - 共用映像與啟動設定：`container/Dockerfile`、`container/compose-entrypoint.sh` 與唯讀掛載至 `/mnt/docker-config` 的 `container/docker/`（`entrypoint.sh`、`zshrc`、`zprofile`、`sshd_config`）。
  - 雙平台部署與發布：`container/windows/` 與 `container/linux/`（供 `linux-gui` 與 `linux-cli` 共用）各自維護 `docker-compose.yml`、`.env.example` 與 `docker-compose.override.yml.example`；`publish-docker.sh` 與 `publish-docker.ps1` 為對等發布腳本，變更參數或行為時須雙邊同步。
  - **持久化目錄連動**：新增或調整容器持久化設定目錄時，須同步更新 `container/windows/docker-compose.yml`、`container/windows/.env.example`、`container/linux/docker-compose.yml`、`container/linux/.env.example`、`linux-cli/setup-linux-cli.sh`（`BASECAMP_DIRECTORIES`）、`linux-gui/1-system.sh`（`BASECAMP_DIRECTORIES`）、`container/docker/entrypoint.sh`（`configure_ai_config_dirs`）及對應 `README.md`。

## 語言、相容性與檔案編碼約束

1. **Windows PowerShell 5.1 / 7 雙相容與編碼**
   - `windows-gui/**/*.ps1` 與 `linux-cli/setup-linux-cli.ps1` 必須同時相容內建 **Windows PowerShell 5.1** 與 **PowerShell 7**，檔頭標註 `#requires -Version 5.1`，並維持 **UTF-8 with BOM** 編碼與 **LF** 換行。
   - 需要 PowerShell 7 專屬能力時（如含註解 JSONC 解析 `ConvertFrom-Json -AsHashtable`、安裝 PS7 使用者模組、執行外部遠端安裝器），一律透過 `pwsh` 獨立子程序執行。
   - 一律以 `$PSScriptRoot` 組合相對路徑，檔案操作使用 `-LiteralPath`，並妥善跳脫空白、繁體中文、一般／彎單引號與中括號；呼叫外部命令透過 `Invoke-ExternalCommand` 驗證結束碼，失敗即停止，**不自動改用其他套件管理器重試**。
   - `windows-gui/AutoHotKey/autohotkey.ahk` 固定使用 AutoHotkey v2（`#Requires AutoHotkey v2.0`）。
2. **Shell、容器與文件編碼**
   - 所有 Bash／Zsh（`.sh`、`zshrc`、`zprofile`）、Python（`.py`）、`Dockerfile`、`.env`／`.example.env`、YAML、JSON 與 Markdown 維持 **UTF-8（無 BOM）** 與 **LF** 換行。
   - Bash 腳本維持 `set -Eeuo pipefail`；`container/docker/entrypoint.sh` 檔尾保留 `if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then main "$@"; fi` 以支援單元測試單獨 `source` 函式驗證。

## 公開儲存庫安全與主機權限邊界

- **嚴禁硬編碼私有／個人敏感資訊**：本儲存庫為公開（Public）專案，個人與公司信箱、內部伺服器／私有 NuGet URL、內部 Git 網域、特定私鑰檔名與帳號路徑，一律透過未進版控的 `windows-gui/config.ps1`、`linux-gui/config.env`、`container/*/.env` 或 `container/*/docker-compose.override.yml` 注入，嚴禁寫入受版控檔案。
- **主機權限邊界**：容器入口腳本僅驗證工作區（`/workspace`）與一般掛載目錄讀寫權限，**不得遞迴修改主機工作區擁有者或放寬主機 `/var/run/docker.sock` 權限**（僅依特定工具私有目錄需求如 `lazyprocess` 初始化根目錄本身）。

## 文件同步與驗證規範

- 本專案為宿主機與容器基礎設施專案，不套用 DDD、CQRS、DI 或單一類型檔案等應用程式架構規範。
- 變更各模組流程、環境變數、持久化掛載、套件來源、快捷鍵或發布參數時，必須同步更新根目錄 [README.md](./README.md) 與對應子模組的 `README.md`。
- 新增獨立非瑣碎的容器入口邏輯時，以 Python 內建 `unittest` 於 `container/tests/` 撰寫隔離測試。
- 每次變更完成後，必須依序通過以下檢查：
  1. Bash 語法檢查：`bash -n container/compose-entrypoint.sh container/docker/entrypoint.sh container/publish-docker.sh linux-cli/setup-linux-cli.sh linux-gui/*.sh linux-gui/optional/*.sh`
  2. Zsh 語法檢查：`zsh -n container/docker/zshrc container/docker/zprofile`
  3. 容器單元測試：`python3 -B -m unittest discover -s container/tests -v`（務必加上 `-B` 避免產生 `__pycache__`）
  4. PowerShell 與編碼靜態檢查：確認宿主機 `.ps1` 維持 UTF-8 with BOM + LF、無 CRLF 混入（具備 `pwsh` 時以 PowerShell AST Parser 驗證語法），且 JSON 設定檔可由 `python3 -m json.tool` 正常解析。
