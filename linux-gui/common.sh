#!/usr/bin/env bash
# linux-gui 共用環境檢查、設定檔載入、管理區塊寫入與 GitHub Release 下載輔助函式。

set -Eeuo pipefail

readonly LINUX_GUI_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly LINUX_GUI_REPO_ROOT="$(cd -- "${LINUX_GUI_ROOT}/.." && pwd)"
readonly LINUX_GUI_CONFIG_FILE="${LINUX_GUI_ROOT}/config.env"
readonly OS_RELEASE_FILE="/etc/os-release"
readonly MIN_UBUNTU_MAJOR=26
readonly TZ_PATTERN='^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$'
readonly FILE_METADATA_FORMAT='%u:%g:%a'

info() {
    printf '\033[1;34m==>\033[0m %s\n' "$*"
}

warn() {
    printf '\033[1;33m警告：\033[0m%s\n' "$*" >&2
}

fail() {
    printf '\033[1;31m錯誤：\033[0m%s\n' "$*" >&2
    exit 1
}

## 驗證執行身分、家目錄安全性與 Ubuntu Desktop 26.04+ x86_64 系統環境。
require_ubuntu_desktop_user() {
    [[ "$(uname -s)" == "Linux" ]] || fail "此腳本僅支援 Linux 系統。"

    if [[ "${EUID}" -eq 0 ]]; then
        fail "請以一般桌面登入帳號直接執行此腳本，勿對整支腳本使用 sudo（系統層級操作會於內部自動呼叫 sudo）。"
    fi

    command -v sudo >/dev/null 2>&1 || fail "找不到 sudo 指令，請確認系統已安裝並授權目前帳號使用 sudo。"
    [[ -n "${HOME:-}" && -d "${HOME}" && ! -L "${HOME}" && -O "${HOME}" ]] \
        || fail "HOME 目錄必須為目前帳號擁有的一般目錄，且不得為符號連結：'${HOME:-}'"

    [[ -r "${OS_RELEASE_FILE}" ]] || fail "無法讀取系統發行版資訊：${OS_RELEASE_FILE}"
    local distro_id="" version_id="" major_version=""
    # shellcheck source=/dev/null
    source "${OS_RELEASE_FILE}"
    distro_id="${ID:-}"
    version_id="${VERSION_ID:-}"
    major_version="${version_id%%.*}"

    if [[ "${distro_id}" != "ubuntu" || ! "${major_version}" =~ ^[0-9]+$ ]] \
        || (( major_version < MIN_UBUNTU_MAJOR )); then
        fail "此流程針對 Ubuntu Desktop ${MIN_UBUNTU_MAJOR}.04+ 設計（偵測到：ID=${distro_id:-unknown} VERSION_ID=${version_id:-unknown}）。"
    fi

    local arch
    arch="$(dpkg --print-architecture)"
    [[ "${arch}" == "amd64" ]] || fail "此流程目前僅支援 amd64（x86_64）架構（偵測到：${arch}）。"
}

## 安全載入 linux-gui/config.env；檔案須為本人擁有的一般檔案（非符號連結）。
## 傳入 --optional 時允許尚未建立 config.env（供不需要個人設定的步驟使用）。
load_gui_config() {
    local mode="${1:---required}"
    if [[ ! -e "${LINUX_GUI_CONFIG_FILE}" && ! -L "${LINUX_GUI_CONFIG_FILE}" ]]; then
        if [[ "${mode}" == "--optional" ]]; then
            return 0
        fi
        fail "找不到 ${LINUX_GUI_CONFIG_FILE}，請先將 config.example.env 複製為 config.env 並填入個人資訊。"
    fi

    [[ ! -L "${LINUX_GUI_CONFIG_FILE}" && -f "${LINUX_GUI_CONFIG_FILE}" \
        && -O "${LINUX_GUI_CONFIG_FILE}" && -r "${LINUX_GUI_CONFIG_FILE}" ]] \
        || fail "設定檔必須是目前帳號擁有且可讀的一般檔案（不得為符號連結）：${LINUX_GUI_CONFIG_FILE}"

    # shellcheck source=/dev/null
    source "${LINUX_GUI_CONFIG_FILE}"
}

## 確保目標檔案不是符號連結或多重硬連結，且既有標記區塊結構完整無重複。
validate_managed_target() {
    local target="$1"
    local begin_marker="$2"
    local end_marker="$3"
    local require_owner="${4:-user}"

    [[ ! -L "${target}" ]] || fail "設定檔不得為符號連結：${target}"
    [[ -e "${target}" ]] || return 0

    [[ -f "${target}" && "$(stat -c %h -- "${target}")" == "1" ]] \
        || fail "設定檔必須是無多重硬連結的一般檔案：${target}"

    if [[ "${require_owner}" == "user" ]]; then
        [[ -O "${target}" && -r "${target}" && -w "${target}" ]] \
            || fail "設定檔必須由目前帳號擁有且可讀寫：${target}"
    fi

    awk -v begin="${begin_marker}" -v end="${end_marker}" '
        $0 == begin { if (started || finished) exit 1; started = 1; next }
        $0 == end { if (!started || finished) exit 1; finished = 1 }
        END { if (started != finished) exit 1 }
    ' "${target}" || fail "設定檔內的管理區塊標記不完整或重複，已停止並保留原檔：${target}"
}

## 以同目錄原子暫存檔更新使用者設定檔內的受管區塊，保留既有權限與區塊外內容。
write_user_managed_block() {
    local target="$1"
    local block_content="$2"
    local begin_marker="$3"
    local end_marker="$4"
    local default_mode="${5:-0644}"

    validate_managed_target "${target}" "${begin_marker}" "${end_marker}" "user"

    local parent_dir
    parent_dir="$(dirname -- "${target}")"
    [[ -d "${parent_dir}" ]] || mkdir -p -- "${parent_dir}"

    local candidate block_file source_file="/dev/null"
    candidate="$(mktemp "${target}.basecamp.XXXXXX")"
    block_file="$(mktemp "${target}.block.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -f -- '${candidate}' '${block_file}'" RETURN

    printf '%s\n%s\n%s\n' "${begin_marker}" "${block_content}" "${end_marker}" > "${block_file}"

    if [[ -f "${target}" ]]; then
        cp -p -- "${target}" "${candidate}"
        source_file="${target}"
    else
        chmod "${default_mode}" "${candidate}"
    fi

    awk -v begin="${begin_marker}" -v end="${end_marker}" -v bfile="${block_file}" '
        function print_block(line) {
            while ((getline line < bfile) > 0) print line
            close(bfile)
        }
        $0 == begin { print_block(); managed = 1; found = 1; next }
        $0 == end { managed = 0; next }
        !managed { print }
        END { if (!found) { if (NR) print ""; print_block() } }
    ' "${source_file}" > "${candidate}"

    if [[ -f "${target}" ]] && cmp -s -- "${candidate}" "${target}"; then
        return 0
    fi

    if [[ -f "${target}" ]]; then
        [[ "$(stat -c "${FILE_METADATA_FORMAT}" -- "${target}")" == "$(stat -c "${FILE_METADATA_FORMAT}" -- "${candidate}")" ]] \
            || fail "無法保留原設定檔擁有者或權限，已中止寫入：${target}"
    fi

    mv -T -- "${candidate}" "${target}"
}

## 以 root 權限原子更新系統設定檔（如 /etc/environment）內的受管區塊。
write_root_managed_block() {
    local target="$1"
    local block_content="$2"
    local begin_marker="$3"
    local end_marker="$4"
    local default_mode="${5:-0644}"

    validate_managed_target "${target}" "${begin_marker}" "${end_marker}" "root"

    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-root-block.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    printf '%s\n%s\n%s\n' "${begin_marker}" "${block_content}" "${end_marker}" > "${work_dir}/block"

    local source_file="/dev/null"
    if [[ -f "${target}" ]]; then
        cp -- "${target}" "${work_dir}/source"
        source_file="${work_dir}/source"
    fi

    awk -v begin="${begin_marker}" -v end="${end_marker}" -v bfile="${work_dir}/block" '
        function print_block(line) {
            while ((getline line < bfile) > 0) print line
            close(bfile)
        }
        $0 == begin { print_block(); managed = 1; found = 1; next }
        $0 == end { managed = 0; next }
        !managed { print }
        END { if (!found) { if (NR) print ""; print_block() } }
    ' "${source_file}" > "${work_dir}/candidate"

    if [[ -f "${target}" ]] && cmp -s -- "${work_dir}/candidate" "${target}"; then
        return 0
    fi

    local target_dir candidate_in_dir
    target_dir="$(dirname -- "${target}")"
    candidate_in_dir="$(sudo mktemp "${target_dir}/.basecamp.XXXXXX")"
    sudo cp -- "${work_dir}/candidate" "${candidate_in_dir}"
    sudo chown root:root "${candidate_in_dir}"
    if [[ -f "${target}" ]]; then
        sudo chmod --reference="${target}" "${candidate_in_dir}"
    else
        sudo chmod "${default_mode}" "${candidate_in_dir}"
    fi
    sudo mv -T -- "${candidate_in_dir}" "${target}"
}

## 確認 GNOME gsettings 與目前使用者的 D-Bus session 可正常寫入。
ensure_gsettings_session() {
    command -v gsettings >/dev/null 2>&1 || fail "找不到 gsettings，請確認執行於 Ubuntu GNOME 桌面環境。"
    if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -d "/run/user/${UID}" && -S "/run/user/${UID}/bus" ]]; then
        export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${UID}/bus"
    fi
    [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]] \
        || fail "找不到使用者 D-Bus Session（DBUS_SESSION_BUS_ADDRESS），請在桌面圖形登入工作階段的終端機內執行。"
}

## 檢查指定 gsettings schema 是否存在於當前系統。
has_gsettings_schema() {
    local schema="$1"
    gsettings list-schemas | grep -Fxq -- "${schema}"
}

## 從 GitHub Releases API 查詢指定 repo 最新正式版中符合 amd64/x64 的 .deb 下載網址並以 APT 安裝。
install_github_latest_deb() {
    local package_name="$1"
    local github_repo="$2"

    if dpkg-query -W -f='${db:Status-Status}\n' "${package_name}" 2>/dev/null | grep -Fxq "installed"; then
        info "${package_name} 已安裝，跳過下載。"
        return 0
    fi

    info "從 GitHub Releases (${github_repo}) 查詢最新 amd64 .deb 套件..."
    local api_url="https://api.github.com/repos/${github_repo}/releases/latest"
    local release_json download_url
    release_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "${api_url}")" \
        || fail "無法讀取 GitHub Releases API：${api_url}"

    download_url="$(python3 -c '
import json
import re
import sys

data = json.load(sys.stdin)
assets = data.get("assets") or []
arch_ok = re.compile(r"(amd64|x86_64|x64)", re.IGNORECASE)
arch_bad = re.compile(r"(arm64|aarch64|armv7|i386)", re.IGNORECASE)

candidates = []
for asset in assets:
    name = asset.get("name") or ""
    url = asset.get("browser_download_url") or ""
    if not name.lower().endswith(".deb") or not url:
        continue
    if arch_bad.search(name):
        continue
    if arch_ok.search(name):
        candidates.append((0 if "vnext" not in name.lower() else 1, url))

if not candidates:
    for asset in assets:
        name = asset.get("name") or ""
        url = asset.get("browser_download_url") or ""
        if name.lower().endswith(".deb") and url and not arch_bad.search(name):
            candidates.append((2, url))

if not candidates:
    sys.exit(1)

candidates.sort(key=lambda item: item[0])
print(candidates[0][1])
' <<<"${release_json}")" || fail "在 ${github_repo} 最新 Release 找不到適用於 amd64 的 .deb 套件。"

    local work_dir deb_file
    work_dir="$(mktemp -d "/tmp/basecamp-deb.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN
    # apt _apt 帳號安裝本機 .deb 時需能讀取暫存目錄
    chmod 0755 "${work_dir}"
    deb_file="${work_dir}/package.deb"

    info "下載 ${download_url} ..."
    curl -fL --retry 3 -o "${deb_file}" "${download_url}" || fail "下載失敗：${download_url}"
    [[ -s "${deb_file}" ]] || fail "下載的 .deb 檔案為空：${download_url}"
    chmod 0644 "${deb_file}"

    sudo apt-get install -y --no-remove "${deb_file}"
}
