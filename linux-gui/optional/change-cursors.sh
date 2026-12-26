#!/usr/bin/env bash
# 安裝並套用 Linux 原生深色游標主題（預設使用 Ubuntu 官方套件庫的 Bibata-Modern-Classic，
# 亦可以 --theme numix 套用上游 Numix-Cursor），並授權 Flatpak 應用程式讀取游標設定。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "${SCRIPT_DIR}/../common.sh"

usage() {
    printf '用法：bash %s [--theme bibata|numix]\n' "$0"
}

install_bibata_cursor() {
    info "透過 APT 安裝 bibata-cursor-theme ..."
    sudo apt-get update
    sudo apt-get install -y --no-remove bibata-cursor-theme
}

install_numix_cursor() {
    local icons_dir="${HOME}/.local/share/icons"
    local target_dir="${icons_dir}/Numix-Cursor"
    if [[ -d "${target_dir}" ]]; then
        info "Numix-Cursor 已存在於 ${target_dir}，跳過下載。"
        return 0
    fi

    info "從上游 numixproject/numix-cursor-theme 下載原生 Linux 游標主題..."
    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-numix-cursor.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    git clone --depth=1 -- https://github.com/numixproject/numix-cursor-theme.git "${work_dir}/repo"
    [[ -d "${work_dir}/repo/Numix-Cursor" ]] \
        || fail "上游儲存庫結構不含預編譯的 Numix-Cursor 目錄。"

    install -d -m 0755 "${icons_dir}"
    cp -a "${work_dir}/repo/Numix-Cursor" "${target_dir}"
}

main() {
    require_ubuntu_desktop_user
    ensure_gsettings_session

    local theme_choice="bibata"
    while (( $# > 0 )); do
        case "$1" in
            --theme)
                [[ $# -ge 2 ]] || fail "--theme 需要指定 bibata 或 numix。"
                theme_choice="$2"
                shift 2
                ;;
            -h|--help)
                usage
                return 0
                ;;
            *)
                fail "不支援的參數：'$1'（$(usage)）"
                ;;
        esac
    done

    local cursor_theme_name=""
    case "${theme_choice}" in
        bibata)
            install_bibata_cursor
            cursor_theme_name="Bibata-Modern-Classic"
            ;;
        numix)
            install_numix_cursor
            cursor_theme_name="Numix-Cursor"
            ;;
        *)
            fail "不支援的游標主題選項：'${theme_choice}'（僅支援 bibata 或 numix）。"
            ;;
    esac

    has_gsettings_schema "org.gnome.desktop.interface" \
        || fail "找不到 org.gnome.desktop.interface schema。"
    gsettings set org.gnome.desktop.interface cursor-theme "${cursor_theme_name}"

    # 讓沙箱化的 Flatpak GUI 應用程式一併讀取相同的游標主題
    if command -v flatpak >/dev/null 2>&1; then
        flatpak --user override --filesystem=xdg-data/icons:ro --filesystem=/usr/share/icons:ro
    fi

    info "游標主題已套用為：${cursor_theme_name}"
}

main "$@"
