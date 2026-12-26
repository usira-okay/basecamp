#!/usr/bin/env bash
# 將目前使用者的 XDG 桌面目錄（XDG_DESKTOP_DIR）指向 config.env 設定的既有資料夾。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "${SCRIPT_DIR}/../common.sh"

main() {
    require_ubuntu_desktop_user
    load_gui_config --required

    local raw_path="${DESKTOP_PATH:-}"
    [[ -n "${raw_path//[[:space:]]/}" ]] \
        || fail "config.env 的 DESKTOP_PATH 不可為空白。"
    [[ -d "${raw_path}" ]] \
        || fail "DESKTOP_PATH 必須指向已存在的實體目錄：'${raw_path}'"

    command -v xdg-user-dirs-update >/dev/null 2>&1 \
        || fail "找不到 xdg-user-dirs-update，請先完成 1-system.sh。"

    local resolved_path
    resolved_path="$(cd -- "${raw_path}" && pwd)"

    xdg-user-dirs-update --set DESKTOP "${resolved_path}"
    local effective_path
    effective_path="$(xdg-user-dir DESKTOP)"
    [[ "${effective_path}" == "${resolved_path}" ]] \
        || fail "XDG 桌面目錄驗證不符（預期 '${resolved_path}'，實際 '${effective_path}'）。"

    info "XDG 桌面路徑已更新為 '${effective_path}'（若檔案管理員已開啟，重新開啟視窗或重新登入即顯示新位置）。"
}

main "$@"
