#!/usr/bin/env bash
# 第 1 階段：Ubuntu Desktop 26.04 系統基礎、Docker Engine、Fcitx5 新酷音、
# Maple Mono NF CN 字型、Ptyxis 與 GNOME 桌面快捷鍵，以及 ~/basecamp 容器掛載目錄。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

readonly DOCKER_KEYRING_DIR="/etc/apt/keyrings"
readonly DOCKER_KEYRING_FILE="${DOCKER_KEYRING_DIR}/docker.asc"
readonly DOCKER_SOURCE_FILE="/etc/apt/sources.list.d/docker.sources"
readonly DOCKER_REPOSITORY_URL="https://download.docker.com/linux/ubuntu"
readonly -a DOCKER_CONFLICTING_PACKAGES=(
    docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc
)
readonly -a DOCKER_PACKAGES=(
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
)

readonly -a SYSTEM_BASE_PACKAGES=(
    build-essential
    clang
    lld
    pkg-config
    libssl-dev
    ca-certificates
    curl
    wget
    gnupg
    git
    zsh
    keychain
    openssh-client
    software-properties-common
    unzip
    zip
    xz-utils
    7zip
    jq
    python3
    python3-pip
    python3-venv
    fontconfig
    flatpak
    gnome-software-plugin-flatpak
    wl-clipboard
    xdg-user-dirs
    lm-sensors
    btop
    nvtop
    ufw
)

readonly -a FCITX5_PACKAGES=(
    fcitx5
    fcitx5-chewing
    fcitx5-config-qt
    fcitx5-frontend-gtk3
    fcitx5-frontend-gtk4
    fcitx5-frontend-qt6
    im-config
)

readonly FCITX5_ENV_BEGIN="# BEGIN basecamp-fcitx5-env"
readonly FCITX5_ENV_END="# END basecamp-fcitx5-env"
readonly MAPLE_FONT_REPO="subframe7536/maple-font"
readonly MAPLE_FONT_DIR="${HOME}/.local/share/fonts/MapleMono-NF-CN"
readonly TERMINAL_FONT_NAME="Maple Mono NF CN 12"

# 與 container/linux/.env.example 及 linux-cli/setup-linux-cli.sh 對齊的容器持久化掛載目錄。
readonly BASECAMP_DIR="${HOME}/basecamp"
readonly BASECAMP_CLAUDE_JSON="${BASECAMP_DIR}/backup/.claude.json"
readonly -a BASECAMP_DIRECTORIES=(
    "${BASECAMP_DIR}/ssh"
    "${BASECAMP_DIR}/workspaces/SourceCode"
    "${BASECAMP_DIR}/workspaces/Shared"
    "${BASECAMP_DIR}/backup/powerlevel10k"
    "${BASECAMP_DIR}/backup/.config/gh"
    "${BASECAMP_DIR}/backup/.config/busyprocess"
    "${BASECAMP_DIR}/backup/.config/lazyprocess"
    "${BASECAMP_DIR}/backup/.copilot"
    "${BASECAMP_DIR}/backup/.codex"
    "${BASECAMP_DIR}/backup/.claude"
    "${BASECAMP_DIR}/backup/.gemini"
    "${BASECAMP_DIR}/backup/.agents"
)

configure_timezone() {
    local target_tz="${TIME_ZONE:-Asia/Taipei}"
    [[ "${target_tz}" =~ ${TZ_PATTERN} ]] || fail "TIME_ZONE 格式無效：'${target_tz}'"
    info "設定系統時區為 ${target_tz} ..."
    sudo timedatectl set-timezone "${target_tz}"
    info "目前系統時區：$(timedatectl show --property=Timezone --value)"
}

install_system_packages_and_flathub() {
    info "更新 APT 套件索引並安裝系統基礎與原生編譯工具..."
    sudo apt-get update
    sudo apt-get install -y --no-remove "${SYSTEM_BASE_PACKAGES[@]}"

    info "設定 Flathub 套件來源..."
    sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
}

install_docker_engine() {
    info "檢查並安裝原生 Docker Engine..."
    local package_statuses pkg
    local -a conflicts=()
    package_statuses=$'\n'"$(dpkg-query -W -f='${Package}\t${db:Status-Status}\n')"$'\n'
    for pkg in "${DOCKER_CONFLICTING_PACKAGES[@]}"; do
        if [[ "${package_statuses}" == *$'\n'"${pkg}"$'\tinstalled\n'* ]]; then
            conflicts+=("${pkg}")
        fi
    done
    if (( ${#conflicts[@]} > 0 )); then
        fail "系統已安裝與官方 Docker Engine 衝突的套件（${conflicts[*]}）；請先手動確認並移除後再重試。"
    fi

    # shellcheck source=/dev/null
    source "${OS_RELEASE_FILE}"
    local codename="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
    [[ -n "${codename}" ]] || fail "無法從 ${OS_RELEASE_FILE} 判斷 Ubuntu 發行版代號。"
    local arch
    arch="$(dpkg --print-architecture)"

    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-gui-docker.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: %s\n' \
        "${DOCKER_REPOSITORY_URL}" "${codename}" "${arch}" "${DOCKER_KEYRING_FILE}" \
        > "${work_dir}/docker.sources"

    if [[ -e "${DOCKER_SOURCE_FILE}" ]]; then
        [[ -f "${DOCKER_SOURCE_FILE}" && ! -L "${DOCKER_SOURCE_FILE}" ]] \
            || fail "既有 Docker APT 來源路徑異常：${DOCKER_SOURCE_FILE}"
        cmp -s -- "${work_dir}/docker.sources" "${DOCKER_SOURCE_FILE}" \
            || fail "既有 ${DOCKER_SOURCE_FILE} 內容與預期不符，已保留原設定請人工確認。"
    fi

    curl -fsSL "${DOCKER_REPOSITORY_URL}/gpg" -o "${work_dir}/docker.asc"
    sudo install -m 0755 -d "${DOCKER_KEYRING_DIR}"
    sudo install -m 0644 -- "${work_dir}/docker.asc" "${DOCKER_KEYRING_FILE}"
    if [[ ! -e "${DOCKER_SOURCE_FILE}" ]]; then
        sudo install -m 0644 -- "${work_dir}/docker.sources" "${DOCKER_SOURCE_FILE}"
    fi

    sudo apt-get update
    sudo apt-get install -y --no-remove "${DOCKER_PACKAGES[@]}"
    sudo systemctl enable --now docker.service
    systemctl is-active --quiet docker.service || fail "docker.service 未成功啟動。"

    local current_user
    current_user="$(id -un)"
    sudo usermod -aG docker "${current_user}"
    info "Docker Engine 已就緒，已將 ${current_user} 加入 docker 群組（重新登入後免 sudo 生效）。"
}

configure_fcitx5_chewing() {
    info "安裝並設定 Fcitx5 與新酷音輸入法（Ubuntu 26.04 GNOME Wayland）..."
    sudo apt-get install -y --no-remove "${FCITX5_PACKAGES[@]}"
    im-config -n fcitx5

    local fcitx_env_block
    fcitx_env_block="$(cat <<'EOF'
XMODIFIERS=@im=fcitx
QT_IM_MODULE=fcitx
GTK_IM_MODULE=fcitx
SDL_IM_MODULE=fcitx
EOF
)"
    write_root_managed_block "/etc/environment" "${fcitx_env_block}" "${FCITX5_ENV_BEGIN}" "${FCITX5_ENV_END}" "0644"

    # 確保 GTK3 設定同步指定 fcitx 橋接模組名稱
    local gtk3_dir="${HOME}/.config/gtk-3.0"
    local gtk3_ini="${gtk3_dir}/settings.ini"
    install -d -m 0755 "${gtk3_dir}"
    if [[ ! -e "${gtk3_ini}" ]]; then
        printf '[Settings]\ngtk-im-module=fcitx\n' > "${gtk3_ini}"
    elif ! grep -Eq '^[[:blank:]]*gtk-im-module[[:blank:]]*=' "${gtk3_ini}"; then
        if grep -Fxq '[Settings]' "${gtk3_ini}"; then
            python3 -c '
from pathlib import Path
import sys
p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
p.write_text(text.replace("[Settings]", "[Settings]\ngtk-im-module=fcitx", 1), encoding="utf-8")
' "${gtk3_ini}"
        else
            printf '\n[Settings]\ngtk-im-module=fcitx\n' >> "${gtk3_ini}"
        fi
    fi

    # 設定登入自動啟動 Fcitx5
    if [[ -f /usr/share/applications/org.fcitx.Fcitx5.desktop ]]; then
        install -d -m 0755 "${HOME}/.config/autostart"
        install -m 0644 /usr/share/applications/org.fcitx.Fcitx5.desktop \
            "${HOME}/.config/autostart/org.fcitx.Fcitx5.desktop"
    fi

    # 僅在尚未建立 Fcitx5 profile 時初始化「美式英文（預設）＋ 新酷音」雙輸入法，保留使用者既有調整
    local fcitx_profile_dir="${HOME}/.config/fcitx5"
    local fcitx_profile="${fcitx_profile_dir}/profile"
    install -d -m 0755 "${fcitx_profile_dir}"
    if [[ ! -e "${fcitx_profile}" ]]; then
        cat > "${fcitx_profile}" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=chewing

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=chewing
Layout=

[GroupOrder]
0=Default
EOF
    fi
}

install_maple_mono_font() {
    if [[ -d "${MAPLE_FONT_DIR}" ]] && compgen -G "${MAPLE_FONT_DIR}/*.ttf" >/dev/null; then
        info "Maple Mono NF CN 字型已存在於 ${MAPLE_FONT_DIR}，跳過下載。"
        return 0
    fi

    info "下載並安裝 Maple Mono NF CN 字型..."
    local api_url="https://api.github.com/repos/${MAPLE_FONT_REPO}/releases/latest"
    local release_json download_url
    release_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "${api_url}")" \
        || fail "無法讀取 Maple Mono GitHub Releases API：${api_url}"

    download_url="$(python3 -c '
import json
import sys

data = json.load(sys.stdin)
assets = data.get("assets") or []
preferred = ("MapleMono-NF-CN-unhinted.zip", "MapleMono-NF-CN.zip")
by_name = {a.get("name"): a.get("browser_download_url") for a in assets}
for name in preferred:
    if by_name.get(name):
        print(by_name[name])
        sys.exit(0)
for name, url in by_name.items():
    if name and url and "maplemono-nf-cn" in name.lower() and name.lower().endswith(".zip"):
        print(url)
        sys.exit(0)
sys.exit(1)
' <<<"${release_json}")" || fail "在 ${MAPLE_FONT_REPO} 最新 Release 找不到 MapleMono-NF-CN 字型壓縮檔。"

    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-font.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    curl -fL --retry 3 -o "${work_dir}/font.zip" "${download_url}" || fail "字型下載失敗：${download_url}"
    unzip -q "${work_dir}/font.zip" -d "${work_dir}/extracted"

    install -d -m 0755 "${MAPLE_FONT_DIR}"
    local copied=0 font_file
    while IFS= read -r -d '' font_file; do
        install -m 0644 -- "${font_file}" "${MAPLE_FONT_DIR}/"
        copied=1
    done < <(find "${work_dir}/extracted" -type f \( -iname '*.ttf' -o -iname '*.otf' \) -print0)

    (( copied == 1 )) || fail "解壓縮後找不到任何 .ttf 或 .otf 字型檔。"
    fc-cache -f "${MAPLE_FONT_DIR}"
    info "Maple Mono NF CN 字型安裝完成。"
}

configure_gnome_and_ptyxis() {
    ensure_gsettings_session
    info "設定 Ptyxis 終端機字型、GNOME 檔案管理員、電源與全域快捷鍵..."

    if has_gsettings_schema "org.gnome.desktop.interface"; then
        gsettings set org.gnome.desktop.interface monospace-font-name "${TERMINAL_FONT_NAME}"
    fi

    if has_gsettings_schema "org.gnome.Ptyxis"; then
        gsettings set org.gnome.Ptyxis use-system-font false
        gsettings set org.gnome.Ptyxis font-name "${TERMINAL_FONT_NAME}"
    else
        warn "未偵測到 org.gnome.Ptyxis schema，已僅設定系統預設等寬字型。"
    fi

    # 顯示隱藏檔案（對齊 Windows Explorer 顯示隱藏檔與副檔名）
    if has_gsettings_schema "org.gnome.nautilus.preferences"; then
        gsettings set org.gnome.nautilus.preferences show-hidden-files true
    fi

    # 電源與螢幕關閉時間（對齊 Windows：插電不休眠／60 分鐘關螢幕，電池 120 分鐘休眠）
    if has_gsettings_schema "org.gnome.settings-daemon.plugins.power"; then
        gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type 'nothing'
        gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type 'suspend'
        gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-timeout 7200
    fi
    if has_gsettings_schema "org.gnome.desktop.session"; then
        gsettings set org.gnome.desktop.session idle-delay 1800
    fi

    # 設定 GNOME 原生全域快捷鍵（對應原 AutoHotkey 快捷鍵，並保留使用者既有其他自訂項目）
    if has_gsettings_schema "org.gnome.settings-daemon.plugins.media-keys"; then
        configure_gnome_custom_shortcuts
    fi
}

configure_gnome_custom_shortcuts() {
    local base_path="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"
    local schema="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding"
    local current_raw updated_list

    # 格式：id|顯示名稱|指令|快捷鍵
    local -a shortcuts=(
        "basecamp-cancel-power|Basecamp 取消排程關機或重啟|bash -lc 'systemctl --user stop basecamp-power.timer basecamp-power.service 2>/dev/null || true; shutdown -c 2>/dev/null || true'|<Control><Super><Alt>a"
        "basecamp-reboot|Basecamp 10 秒後重新啟動|bash -lc 'systemctl --user stop basecamp-power.timer basecamp-power.service 2>/dev/null || true; systemd-run --user --on-active=10s --unit=basecamp-power systemctl reboot'|<Control><Super><Alt>r"
        "basecamp-poweroff|Basecamp 10 秒後關機|bash -lc 'systemctl --user stop basecamp-power.timer basecamp-power.service 2>/dev/null || true; systemd-run --user --on-active=10s --unit=basecamp-power systemctl poweroff'|<Control><Super><Alt>s"
        "basecamp-container|Basecamp 進入開發容器|ptyxis --new-window -- zsh -ic 'docker exec -it basecamp zsh; exec zsh'|<Super><Alt>x"
        "basecamp-terminal|Basecamp 開啟終端機|ptyxis --new-window|<Super><Alt>c"
        "basecamp-vscode|Basecamp 開啟 VS Code|code --new-window|<Super><Alt>v"
    )

    current_raw="$(gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings)"
    local -a desired_paths=()
    local entry shortcut_id shortcut_name shortcut_cmd shortcut_binding item_path
    for entry in "${shortcuts[@]}"; do
        IFS='|' read -r shortcut_id shortcut_name shortcut_cmd shortcut_binding <<< "${entry}"
        item_path="${base_path}/${shortcut_id}/"
        desired_paths+=("${item_path}")

        gsettings set "${schema}:${item_path}" name "${shortcut_name}"
        gsettings set "${schema}:${item_path}" command "${shortcut_cmd}"
        gsettings set "${schema}:${item_path}" binding "${shortcut_binding}"
    done

    updated_list="$(python3 -c '
import ast
import re
import sys

raw = sys.argv[1].strip()
desired = sys.argv[2:]
raw_clean = re.sub(r"^@[a-z]+\s+", "", raw)
existing = ast.literal_eval(raw_clean) if raw_clean else []
merged = [p for p in existing if "/basecamp-" not in p]
for p in desired:
    if p not in merged:
        merged.append(p)
print(repr(merged))
' "${current_raw}" "${desired_paths[@]}")"

    gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "${updated_list}"
}

prepare_basecamp_directories() {
    info "建立 ~/basecamp 容器掛載資料目錄（保留既有檔案與目錄）..."
    (
        umask 077
        mkdir -p -- "${BASECAMP_DIRECTORIES[@]}"
        if [[ ! -e "${BASECAMP_CLAUDE_JSON}" ]]; then
            printf '{}\n' > "${BASECAMP_CLAUDE_JSON}"
        fi
    )
    info "容器 bind source 已備妥於：${BASECAMP_DIR}"
}

main() {
    require_ubuntu_desktop_user
    load_gui_config --optional

    configure_timezone
    install_system_packages_and_flathub
    install_docker_engine
    configure_fcitx5_chewing
    install_maple_mono_font
    configure_gnome_and_ptyxis
    prepare_basecamp_directories

    info "第 1 階段完成！建議完成全部階段後登出或重新啟動，讓 docker 群組與 Fcitx5 Wayland 環境變數完整生效。"
}

main "$@"
