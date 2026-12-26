#!/usr/bin/env bash
# 修改 Ubuntu Desktop（GNOME Remote Desktop）的 RDP 連接埠，
# 並同步更新 UFW 防火牆的 Basecamp-RDP TCP／UDP 允許規則。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "${SCRIPT_DIR}/../common.sh"

readonly UFW_RULE_COMMENT="Basecamp-RDP"

usage() {
    printf '用法：bash %s [--port 1-65535]\n' "$0"
}

validate_port() {
    local value="$1"
    if [[ ! "${value}" =~ ^[0-9]+$ ]] || (( 10#${value} < 1 || 10#${value} > 65535 )); then
        fail "RDP 連接埠必須是 1–65535 的整數（輸入值：'${value}'）。"
    fi
}

update_ufw_rdp_rules() {
    local port="$1"
    command -v ufw >/dev/null 2>&1 || fail "找不到 ufw，請先完成 1-system.sh。"

    # 先倒序刪除先前標記為 Basecamp-RDP 的舊連接埠規則，避免更換連接埠後殘留舊埠開放
    local -a old_rule_numbers=()
    readarray -t old_rule_numbers < <(
        sudo ufw status numbered \
            | awk -v tag="# ${UFW_RULE_COMMENT}" '
                index($0, tag) > 0 && match($0, /^\[[[:space:]]*[0-9]+\]/) {
                    num = substr($0, RSTART + 1, RLENGTH - 2)
                    gsub(/[[:space:]]+/, "", num)
                    print num
                }
            ' | sort -rn
    )

    local rule_num
    for rule_num in "${old_rule_numbers[@]}"; do
        [[ -n "${rule_num}" ]] || continue
        sudo ufw --force delete "${rule_num}" >/dev/null
    done

    sudo ufw allow "${port}/tcp" comment "${UFW_RULE_COMMENT}"
    sudo ufw allow "${port}/udp" comment "${UFW_RULE_COMMENT}"
}

main() {
    require_ubuntu_desktop_user
    ensure_gsettings_session

    local port_input=""
    while (( $# > 0 )); do
        case "$1" in
            --port)
                [[ $# -ge 2 ]] || fail "--port 需要提供 1–65535 的整數。"
                port_input="$2"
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

    if [[ -z "${port_input}" ]]; then
        read -r -p "請輸入 GNOME RDP 連接埠（1–65535）：" port_input
    fi
    validate_port "${port_input}"
    local port_number="$(( 10#${port_input} ))"

    if command -v grdctl >/dev/null 2>&1; then
        grdctl rdp set-port "${port_number}"
    elif has_gsettings_schema "org.gnome.desktop.remote-desktop.rdp"; then
        gsettings set org.gnome.desktop.remote-desktop.rdp port "${port_number}"
    else
        fail "找不到 grdctl 或 org.gnome.desktop.remote-desktop.rdp，請確認已安裝 gnome-remote-desktop。"
    fi

    update_ufw_rdp_rules "${port_number}"
    systemctl --user try-restart gnome-remote-desktop.service 2>/dev/null || true

    info "GNOME RDP 連接埠已設定為 ${port_number} 並更新 UFW 規則（請確認已於「設定 -> 系統 -> 遠端桌面」啟用桌面共用與登入憑證）。"
}

main "$@"
