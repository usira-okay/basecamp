#!/usr/bin/env bash
# 第 2 階段：安裝桌面 GUI 應用程式與多媒體／開發輔助工具。
# 採用「官方 APT 儲存庫 + Flatpak（Flathub）」雙軌為主，
# 無 APT／Flathub 來源者以官方 GitHub Releases (.deb) 與 Snap 補齊。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

readonly APT_KEYRING_DIR="/etc/apt/keyrings"

# Ubuntu 26.04 官方套件庫直接提供的工具（對應 FFmpeg、yt-dlp、OpenJDK 25、Graphviz）
readonly -a UBUNTU_APT_APPS=(
    ffmpeg
    yt-dlp
    openjdk-25-jdk
    graphviz
)

# 官方外部 APT 儲存庫提供的桌面與 CLI 套件
readonly -a EXTERNAL_APT_APPS=(
    google-chrome-stable
    code
    gh
    nordvpn
)

# Flathub 桌面 GUI 應用程式（包含原生跨平台軟體與 Windows 專屬軟體之 Linux 首選替代品）
readonly -a FLATHUB_APPS=(
    com.usebruno.Bruno                 # Bruno API Client
    io.dbeaver.DBeaverCommunity        # DBeaver Community
    md.obsidian.Obsidian               # Obsidian
    com.slack.Slack                    # Slack
    com.discordapp.Discord             # Discord
    com.valvesoftware.Steam            # Steam
    com.obsproject.Studio              # OBS Studio
    org.videolan.VLC                   # VLC media player
    org.kde.kdenlive                   # Kdenlive（取代 OpenShot）
    org.remmina.Remmina                # Remmina（取代 mRemoteNG）
    io.missioncenter.MissionCenter     # Mission Center（取代 Argus 工作管理員與硬體監控）
    be.alexandervanhee.gradia          # Gradia（取代 ShareX Wayland 截圖標註）
    io.github.seadve.Kooha             # Kooha（取代 ScreenToGif 螢幕錄製 GIF/MP4）
    com.github.Murmele.Gittyup         # Gittyup（取代 Fork 圖形化 Git 客戶端）
)

configure_external_apt_repositories() {
    info "設定 Google Chrome、VS Code、GitHub CLI 與 NordVPN 官方 APT 儲存庫..."
    sudo install -m 0755 -d "${APT_KEYRING_DIR}"
    local arch
    arch="$(dpkg --print-architecture)"

    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-apt-repos.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    # 1. Google Chrome
    curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
        | gpg --dearmor -o "${work_dir}/google-chrome.gpg"
    sudo install -m 0644 "${work_dir}/google-chrome.gpg" "${APT_KEYRING_DIR}/google-chrome.gpg"
    printf 'deb [arch=%s signed-by=%s/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main\n' \
        "${arch}" "${APT_KEYRING_DIR}" | sudo tee /etc/apt/sources.list.d/google-chrome.list >/dev/null

    # 2. Visual Studio Code
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
        | gpg --dearmor -o "${work_dir}/microsoft-archive-keyring.gpg"
    sudo install -m 0644 "${work_dir}/microsoft-archive-keyring.gpg" \
        "${APT_KEYRING_DIR}/microsoft-archive-keyring.gpg"
    printf 'deb [arch=%s signed-by=%s/microsoft-archive-keyring.gpg] https://packages.microsoft.com/repos/code stable main\n' \
        "${arch}" "${APT_KEYRING_DIR}" | sudo tee /etc/apt/sources.list.d/vscode.list >/dev/null

    # 3. GitHub CLI (gh)
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o "${work_dir}/githubcli-archive-keyring.gpg"
    sudo install -m 0644 "${work_dir}/githubcli-archive-keyring.gpg" \
        "${APT_KEYRING_DIR}/githubcli-archive-keyring.gpg"
    printf 'deb [arch=%s signed-by=%s/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' \
        "${arch}" "${APT_KEYRING_DIR}" | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null

    # 4. NordVPN
    curl -fsSL https://repo.nordvpn.com/gpg/nordvpn_public.asc \
        | gpg --dearmor -o "${work_dir}/nordvpn-archive-keyring.gpg"
    sudo install -m 0644 "${work_dir}/nordvpn-archive-keyring.gpg" \
        "${APT_KEYRING_DIR}/nordvpn-archive-keyring.gpg"
    printf 'deb [arch=%s signed-by=%s/nordvpn-archive-keyring.gpg] https://repo.nordvpn.com/deb/nordvpn/debian stable main\n' \
        "${arch}" "${APT_KEYRING_DIR}" | sudo tee /etc/apt/sources.list.d/nordvpn.list >/dev/null
}

install_apt_applications() {
    info "透過 APT 安裝系統多媒體工具與官方套件庫應用程式..."
    sudo apt-get update
    sudo apt-get install -y --no-remove "${UBUNTU_APT_APPS[@]}" "${EXTERNAL_APT_APPS[@]}"

    if getent group nordvpn >/dev/null; then
        sudo usermod -aG nordvpn "$(id -un)"
    fi
}

install_flatpak_applications() {
    command -v flatpak >/dev/null 2>&1 || fail "找不到 flatpak，請先執行 1-system.sh。"
    info "透過 Flathub 安裝桌面 GUI 應用程式..."
    sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    sudo flatpak install -y --noninteractive flathub "${FLATHUB_APPS[@]}"
}

install_github_deb_applications() {
    # DevToys 2.0 官方 Linux .deb
    install_github_latest_deb "devtoys" "DevToys-app/DevToys"

    # NetPad（跨平台 C#/.NET 互動剪貼簿，取代 LINQPad 8）
    install_github_latest_deb "netpad" "tareqimbasher/NetPad"
}

install_snap_applications() {
    command -v snap >/dev/null 2>&1 || fail "找不到 snap 指令；Ubuntu Desktop 應預設內建 snapd，請確認服務狀態。"

    info "透過 Snap 安裝無 APT／Flathub 官方來源的桌面應用程式（NordPass、Another Redis Desktop Manager）..."
    if ! snap list nordpass >/dev/null 2>&1; then
        sudo snap install nordpass
    else
        info "nordpass (Snap) 已安裝，跳過。"
    fi

    if ! snap list another-redis-desktop-manager >/dev/null 2>&1; then
        sudo snap install another-redis-desktop-manager
    else
        info "another-redis-desktop-manager (Snap) 已安裝，跳過。"
    fi
    # 授權讀取 ~/.ssh 金鑰以支援 Redis SSH Tunnel 連線
    sudo snap connect another-redis-desktop-manager:ssh-keys 2>/dev/null || true
}

main() {
    require_ubuntu_desktop_user

    configure_external_apt_repositories
    install_apt_applications
    install_flatpak_applications
    install_github_deb_applications
    install_snap_applications

    info "第 2 階段應用程式全數安裝完成！"
}

main "$@"
