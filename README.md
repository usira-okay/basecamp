# basecamp

個人跨平台開發工作站與容器環境基地營。清楚區分 **GUI 桌面工作站設定**（Windows 與 Linux Desktop）與 **純終端無頭主機設定**（Linux CLI／Server），並整合 **Docker 跨平台開發容器** 與 **AI CLI 全域規範／Skills 單一真實來源**。

## 目錄架構

| 目錄 | 職責 | 詳細文件 |
| --- | --- | --- |
| [`shared/`](./shared/) | 跨宿主機與容器共用的 AI 全域開發規範（`global-instructions.md`）與 Skills 安裝清單（`ai-skills.json`） | 本頁下方說明 |
| [`windows-gui/`](./windows-gui/) | Windows 圖形工作站裸機佈建腳本（系統設定、WinGet／Scoop、fnm、uv、PowerShell 7 Profile、Windows Terminal、AutoHotkey v2 與本機 AI 環境） | [windows-gui/README.md](./windows-gui/README.md) |
| [`linux-gui/`](./linux-gui/) | Ubuntu Desktop 26.04 圖形工作站獨立佈建腳本（Fcitx5 新酷音、Maple Mono NF CN、Ptyxis／GNOME 快捷鍵、原生 Docker Engine、APT／Flathub／GitHub／Snap 桌面應用、多語言工具鏈、Zsh／Powerlevel10k 與本機 AI 環境） | [linux-gui/README.md](./linux-gui/README.md) |
| [`linux-cli/`](./linux-cli/) | Ubuntu／Debian 純終端無頭主機初始化腳本（SSH 僅限公鑰登入、免密 sudo、時區、Docker Engine、zsh／Powerlevel10k 與 `~/basecamp` 掛載目錄） | [linux-cli/README.md](./linux-cli/README.md) |
| [`container/`](./container/) | 支援 Windows 與 Linux 宿主機的 Ubuntu 24.04 開發容器（.NET、Node.js、Rust／Tauri、`cargo-xwin`、Python／uv、SSH Server 與 AI CLI 持久化） | [container/README.md](./container/README.md) |

## 快速導覽

### 1. 佈建宿主機（依作業系統與 GUI／CLI 情境擇一執行）

- **Windows GUI 工作站佈建**：依 [windows-gui/README.md](./windows-gui/README.md) 將 `windows-gui/config.example.ps1` 複製為 `config.ps1`，依序執行第 `0` 至 `5` 階段與所需的 `Optional/` 腳本。完成後可使用 Windows Terminal 的 `basecamp` 設定檔或快捷鍵 `Win + Alt + X` 直接進入 `basecamp` 開發容器。
- **Linux GUI 工作站佈建（Ubuntu Desktop 26.04）**：與 `linux-cli` 彼此獨立；依 [linux-gui/README.md](./linux-gui/README.md) 將 `linux-gui/config.example.env` 複製為 `config.env`，依序執行 `1-system.sh`、`2-apps.sh`、`3-dev.sh` 與所需的 `optional/` 腳本。完成後可使用快捷鍵 `Super + Alt + X` 直接進入 `basecamp` 開發容器。
- **Linux CLI 純終端主機初始化**：從 Windows 執行 `.\linux-cli\setup-linux-cli.ps1`，或直接在無頭 Linux 主機執行 `linux-cli/setup-linux-cli.sh`，詳見 [linux-cli/README.md](./linux-cli/README.md)。

### 2. 啟動開發容器

依宿主機平台切換至 `container/windows` 或 `container/linux`（`linux-gui` 與 `linux-cli` 共用 `container/linux`），將 `.env.example` 複製為 `.env`（如需掛載額外工作區，可將 `docker-compose.override.yml.example` 複製為 `docker-compose.override.yml`），再啟動服務：

```bash
docker compose pull
docker compose up -d
```

完整環境變數（含選填的個人／工作區雙 Git 身分、SSH 金鑰映射與私有 NuGet 來源）與映像建置／發布方式，請參閱 [container/README.md](./container/README.md)。

## 共用 AI 規範與 Skills（`shared/`）

- [`shared/global-instructions.md`](./shared/global-instructions.md)：各 AI CLI（GitHub Copilot、Claude Code、Codex、Gemini／Antigravity）共用的全域開發規範唯一來源。
  - Windows GUI 本機：執行 `windows-gui/Optional/Setup AI Environment.ps1` 時同步至 `%USERPROFILE%` 下各 CLI 設定目錄。
  - Linux GUI 本機：執行 `linux-gui/optional/setup-ai-environment.sh` 時同步至 `$HOME` 下各 CLI 設定目錄。
  - 開發容器：由 Compose 唯讀掛載至 `/mnt/shared-config`，每次容器啟動／重啟時自動同步至 `/home/developer` 下各 CLI 設定目錄。
- [`shared/ai-skills.json`](./shared/ai-skills.json)：透過 `npx skills` 安裝的跨平台 Skills 來源清單，由 Windows／Linux GUI 本機安裝腳本與容器入口腳本共同讀取。

## 安全與隱私原則

本儲存庫不包含任何個人信箱、公司內部網址、認證憑證或私鑰。所有環境專屬資訊均透過已被 `.gitignore` 排除的本機檔案注入：

- `windows-gui/config.ps1`
- `linux-gui/config.env`
- `container/windows/.env`、`container/linux/.env`
- `container/windows/docker-compose.override.yml`、`container/linux/docker-compose.override.yml`

## 授權條款

- **專案本體**：本儲存庫的原創佈建腳本、容器設定與說明文件採用 [MIT License](./LICENSE) 授權。
- **第三方游標資源**：[`windows-gui/Cursors/`](./windows-gui/Cursors/) 目錄內隨附之 Numix 游標主題為獨立聚合的第三方美術資產（不適用根目錄 MIT 授權，亦不影響本儲存庫其他檔案之授權條款），依原作者釋出聲明與上游 `GPL-3.0` 授權提供，詳見 [`windows-gui/Cursors/LICENSE.md`](./windows-gui/Cursors/LICENSE.md)。
