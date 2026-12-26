#!/usr/bin/env bash
# 從 config.env 的 SSH_KEY_SOURCE 匯入可辨識的 OpenSSH／PEM 私鑰（及同名 .pub 公鑰）
# 至 ~/.ssh 與 ~/basecamp/ssh，並透過 keychain／ssh-add 載入驗證。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "${SCRIPT_DIR}/../common.sh"

readonly PRIVATE_KEY_HEADER_REGEX='^-----BEGIN ((OPENSSH|RSA|DSA|EC|ENCRYPTED) )?PRIVATE KEY-----$'
readonly -a EXCLUDED_NAMES=(
    authorized_keys
    authorized_keys2
    config
    config-work
    known_hosts
    known_hosts2
    environment
    rc
    basecamp-ssh-agent.sh
)

is_excluded_name() {
    local candidate="$1"
    local name
    for name in "${EXCLUDED_NAMES[@]}"; do
        [[ "${candidate}" != "${name}" ]] || return 0
    done
    return 1
}

ensure_ssh_agent_connected() {
    local status=0
    ssh-add -l >/dev/null 2>&1 || status=$?
    if (( status == 0 || status == 1 )); then
        return 0
    fi
    (( status == 2 )) || fail "ssh-add 回報異常狀態（結束碼 ${status}）。"

    command -v keychain >/dev/null 2>&1 || fail "找不到 keychain，請先完成 1-system.sh。"
    local keychain_env
    keychain_env="$(SHELL=/bin/sh keychain --eval --quiet --noask)"
    eval "${keychain_env}"

    status=0
    ssh-add -l >/dev/null 2>&1 || status=$?
    (( status == 0 || status == 1 )) || fail "無法連線至 SSH agent，請檢查 keychain 與 ssh-agent 狀態。"
}

main() {
    require_ubuntu_desktop_user
    load_gui_config --required

    local key_source="${SSH_KEY_SOURCE:-}"
    [[ -n "${key_source}" && -d "${key_source}" ]] \
        || fail "config.env 的 SSH_KEY_SOURCE 必須指向已存在的目錄：'${key_source}'"

    command -v ssh-add >/dev/null 2>&1 || fail "找不到 ssh-add，請確認已安裝 openssh-client。"

    local -a private_keys=()
    local entry base_name first_line
    while IFS= read -r -d '' entry; do
        base_name="$(basename -- "${entry}")"
        if is_excluded_name "${base_name}"; then
            continue
        fi
        case "${base_name}" in
            *.pub|*.ppk) continue ;;
        esac
        first_line="$(head -n 1 -- "${entry}" | tr -d '\r' || true)"
        if [[ "${first_line}" =~ ${PRIVATE_KEY_HEADER_REGEX} ]]; then
            private_keys+=("${entry}")
        fi
    done < <(find "${key_source}" -maxdepth 1 -type f -print0 | sort -z)

    (( ${#private_keys[@]} > 0 )) \
        || fail "在 SSH_KEY_SOURCE 找不到任何 OpenSSH 或 PEM 格式私鑰：${key_source}"

    local ssh_dest="${HOME}/.ssh"
    local basecamp_ssh_dest="${HOME}/basecamp/ssh"
    [[ ! -L "${ssh_dest}" ]] || fail "~/.ssh 不得為符號連結。"
    install -d -m 0700 "${ssh_dest}"

    ensure_ssh_agent_connected

    local key_path key_name pub_source dest_key
    for key_path in "${private_keys[@]}"; do
        key_name="$(basename -- "${key_path}")"
        dest_key="${ssh_dest}/${key_name}"
        [[ ! -L "${dest_key}" ]] || fail "目標金鑰路徑不得為符號連結：${dest_key}"

        tr -d '\r' < "${key_path}" > "${dest_key}"
        chmod 0600 "${dest_key}"

        pub_source="${key_path}.pub"
        if [[ -f "${pub_source}" && ! -L "${pub_source}" ]]; then
            [[ ! -L "${dest_key}.pub" ]] || fail "目標公鑰路徑不得為符號連結：${dest_key}.pub"
            tr -d '\r' < "${pub_source}" > "${dest_key}.pub"
            chmod 0644 "${dest_key}.pub"
        fi

        # 若已建立 ~/basecamp/ssh 且尚無同名檔案，同步建立容器掛載副本（不覆寫既有檔案）
        if [[ -d "${basecamp_ssh_dest}" && ! -L "${basecamp_ssh_dest}" ]]; then
            if [[ ! -e "${basecamp_ssh_dest}/${key_name}" ]]; then
                install -m 0600 -- "${dest_key}" "${basecamp_ssh_dest}/${key_name}"
            fi
            if [[ -f "${dest_key}.pub" && ! -e "${basecamp_ssh_dest}/${key_name}.pub" ]]; then
                install -m 0644 -- "${dest_key}.pub" "${basecamp_ssh_dest}/${key_name}.pub"
            fi
        fi

        ssh-add "${dest_key}"
        info "成功匯入並載入私鑰：${key_name}"
    done

    info "SSH 金鑰設定完成。"
}

main "$@"
