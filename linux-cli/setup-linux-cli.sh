#!/usr/bin/env bash

# 設定 Linux 純終端主機（CLI／Server），分為兩個階段：
#   sudo bash linux-cli/setup-linux-cli.sh system 使用者名稱 時區
#     以 root 依序限定 SSH 公鑰登入、設定 sudo 免密碼、設定時區、安裝 Git 與 Docker 並將帳號加入 docker 群組。
#   bash linux-cli/setup-linux-cli.sh agent [已存在於 ~/.ssh 的私鑰檔名]
#     以登入帳號本人設定 SSH agent、zsh／oh-my-zsh／Powerlevel10k 與 ~/basecamp 資料目錄；僅套件安裝與變更登入 shell 使用 sudo。

set -Eeuo pipefail

readonly STAGE_SYSTEM='system'
readonly STAGE_AGENT='agent'
readonly OS_RELEASE_FILE='/etc/os-release'
readonly USERNAME_PATTERN='^[a-zA-Z_][a-zA-Z0-9_-]*[$]?$'
readonly TZ_PATTERN='^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$'

# SSH 僅允許公鑰登入；管理區塊標記須與既有主機設定相容，不可更名。
readonly SSH_CONFIG_FILE='/etc/ssh/sshd_config'
readonly SSH_BLOCK_BEGIN='# BEGIN configure-ssh-key-only'
readonly SSH_BLOCK_END='# END configure-ssh-key-only'
readonly SSH_MATCH_DIAGNOSTIC="checking syntax for 'Match "
readonly -a SSH_POLICY=(
    'PubkeyAuthentication yes'
    'AuthenticationMethods publickey'
    'PasswordAuthentication no'
    'KbdInteractiveAuthentication no'
)

# sudo 免密碼
readonly SUDOERS_FILE='/etc/sudoers'
readonly SUDOERS_DIR='/etc/sudoers.d'
readonly SUDOERS_MODE='0440'
readonly SUDO_INCLUDEDIR_PATTERN='^[[:blank:]]*[@#]includedir[[:blank:]]+/etc/sudoers\.d/?[[:blank:]]*(#.*)?$'
readonly SUDO_RULE_PREFIX='99-'
readonly SUDO_RULE_SUFFIX='-nopasswd'
readonly SUDO_RULE_SPEC='ALL=(ALL:ALL) NOPASSWD: ALL'
readonly SUDO_TEMP_TEMPLATE="${SUDOERS_DIR}/.setup-linux-cli-sudo.XXXXXX"

# Git 與 Docker
readonly APT_SOURCE_FILE='/etc/apt/sources.list'
readonly APT_SOURCE_DIR='/etc/apt/sources.list.d'
readonly DOCKER_KEYRING_DIR='/etc/apt/keyrings'
readonly DOCKER_KEYRING_FILE="${DOCKER_KEYRING_DIR}/docker.asc"
readonly DOCKER_SOURCE_FILE="${APT_SOURCE_DIR}/docker.sources"
readonly DOCKER_REPOSITORY_URL='https://download.docker.com/linux'
readonly DOCKER_REPOSITORY_MARKER='download.docker.com/linux/'
readonly DOCKER_SERVICE='docker.service'
readonly DOCKER_GROUP='docker'
readonly DOCKER_SOCKET='unix:///var/run/docker.sock'
readonly DOCKER_SERVER_VERSION_FORMAT='{{.Server.Version}}'
readonly DOCKER_DIRECTORY_MODE='0755'
readonly DOCKER_CONFIG_FILE_MODE='0644'
readonly DOCKER_CODENAME_PATTERN='^[a-z][a-z0-9-]*$'
readonly DOCKER_SOURCE_COMMENT_PATTERN='^[[:blank:]]*#'
readonly DOCKER_TEMP_TEMPLATE='/tmp/setup-linux-cli-docker.XXXXXX'
readonly DOCKER_PACKAGE_STATUS_FORMAT='${Package}\t${db:Status-Status}\n'
readonly DOCKER_INSTALLED_STATUS='installed'
readonly DOCKER_SOURCE_TEMPLATE=$'Types: deb\nURIs: %s/%s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: %s\n'
readonly -a DOCKER_PREREQUISITE_PACKAGES=(git ca-certificates curl)
readonly -a DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
readonly -a DOCKER_CONFLICTING_PACKAGES=(docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc)

# SSH agent 管理區塊標記與 helper 檔名
readonly AGENT_SSH_DIR="${HOME}/.ssh"
readonly AGENT_HELPER_FILE="${AGENT_SSH_DIR}/basecamp-ssh-agent.sh"
readonly AGENT_BLOCK_BEGIN='# BEGIN basecamp-ssh-agent'
readonly AGENT_BLOCK_END='# END basecamp-ssh-agent'
readonly AGENT_DIRECTORY_MODE='0700'
readonly AGENT_FILE_METADATA_FORMAT='%u:%g:%a'
readonly AGENT_UMASK='077'
readonly -a AGENT_PACKAGES=(keychain openssh-client zsh git ca-certificates)

# zsh 提示列：安裝方式與容器（Dockerfile）一致，p10k 設定檔為主機獨立的 ~/.p10k.zsh。
readonly ZSH_BLOCK_BEGIN='# BEGIN basecamp-zsh-theme'
readonly ZSH_BLOCK_END='# END basecamp-zsh-theme'
readonly OMZ_DIR="${HOME}/.oh-my-zsh"
readonly OMZ_REPOSITORY_URL='https://github.com/ohmyzsh/ohmyzsh.git'
readonly P10K_DIR="${OMZ_DIR}/custom/themes/powerlevel10k"
readonly P10K_REPOSITORY_URL='https://github.com/romkatv/powerlevel10k.git'

# 容器 bind source；路徑須與 container/linux/.env.example 的預設值一致，Compose 會將 ~ 展開為執行者家目錄。
readonly BASECAMP_DIR="${HOME}/basecamp"
readonly BASECAMP_SSH_DIR="${BASECAMP_DIR}/ssh"
readonly BASECAMP_CLAUDE_JSON="${BASECAMP_DIR}/backup/.claude.json"
readonly BASECAMP_EMPTY_JSON='{}'
readonly -a BASECAMP_DIRECTORIES=(
    "${BASECAMP_SSH_DIR}"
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

declare -Ar MESSAGES=(
    [usage]='用法：sudo bash linux-cli/setup-linux-cli.sh system 使用者名稱 時區｜bash linux-cli/setup-linux-cli.sh agent [已存在於 ~/.ssh 的私鑰檔名]'
    [error_prefix]='錯誤：'
    [root]='system 階段請使用 sudo 或 root 執行。'
    [linux]='此腳本僅支援 Linux 主機。'
    [missing_command]='缺少必要指令：'
    [username]='帳號名稱格式不支援：'
    [time_zone]='時區格式不支援：'
    [step_ssh]='步驟 1/5：設定 SSH 僅允許公鑰登入。'
    [step_sudo]='步驟 2/5：設定 sudo 免密碼。'
    [step_tz]='步驟 3/5：設定主機時區。'
    [step_docker]='步驟 4/5：安裝 Git 與 Docker。'
    [step_agent]='步驟 5/5：設定登入帳號的 SSH agent、zsh 提示列與 basecamp 資料目錄。'

    [ssh_config]='設定檔不存在、不是一般檔案，或是符號連結：'
    [ssh_service]='找不到執行中的 ssh.service 或 sshd.service。'
    [ssh_daemon]='無法確認 SSH 服務使用的是目前的 OpenSSH 執行檔。'
    [ssh_custom_config]='SSH 服務使用 -f 或 -o 自訂設定，請先人工確認後再設定。'
    [ssh_match]='設定包含 Match 規則，請先人工檢查身分驗證例外；已停止套用。'
    [ssh_validation]='OpenSSH 設定檢查失敗。'
    [ssh_policy]='OpenSSH 的有效設定不符合僅限公鑰登入：'
    [ssh_block]='既有腳本管理區塊不完整，請先人工檢查設定檔。'
    [ssh_backup]='原設定備份：'
    [ssh_restoring]='套用失敗，正在還原原設定。'
    [ssh_restore_failed]='還原失敗，請立刻使用上述備份手動恢復設定。'
    [ssh_restored]='已還原並重新載入原設定。'
    [ssh_reload_failed]='原設定已還原，但重新載入服務失敗；請保留目前連線並檢查服務。'
    [ssh_done]='已套用：SSH 僅允許公鑰登入。'
    [ssh_verify]='請另開終端機確認金鑰登入成功、密碼登入被拒絕，再關閉目前連線。'

    [sudo_unknown_user]='帳號不存在：'
    [sudo_config]='標準 sudoers 設定檔或目錄不存在，或是符號連結。'
    [sudo_includedir]='請先使用 visudo 確認主設定含有 @includedir /etc/sudoers.d。'
    [sudo_conflict]='同名設定不是一般檔案、是符號連結，或內容不同；已保留原檔：'
    [sudo_verification]='指定帳號未通過免密碼 sudo 實測；請檢查其他 sudoers 規則或 PAM 設定。'
    [sudo_rollback]='已清除本次新增的 sudo 規則。'
    [sudo_done]='已設定 sudo 免密碼的帳號：'
    [sudo_rule_file]='設定檔：'

    [tz_done]='主機時區（timedatectl 讀回）：'

    [docker_os_release]='無法讀取發行版資訊：'
    [docker_distribution]='此腳本僅支援 ID 為 ubuntu 或 debian 的發行版：'
    [docker_codename]='找不到有效的發行版代號，無法設定 Docker 官方倉庫。'
    [docker_systemd]='無法連線至 systemd；請在支援 systemd 的標準 Linux 主機執行。'
    [docker_source_directory]='APT 來源目錄不存在，或是符號連結：'
    [docker_conflicting_packages]='已安裝與 Docker 官方套件衝突的套件；請先自行處理，再重新執行：'
    [docker_existing_path]='目標路徑是符號連結或類型不符；已保留原設定：'
    [docker_other_source]='其他 APT 來源檔含有 Docker 官方倉庫；請先自行整合，原檔已保留：'
    [docker_source_conflict]='現有 Docker 來源與預期內容不同；已保留原檔：'
    [docker_service]='Docker 服務未成功啟動；請檢查 systemd 服務紀錄。'
    [docker_server_version]='Docker 伺服器版本：'
    [docker_done]='Git 與 Docker 已安裝，Docker 已啟動並設定開機啟動。已加入 docker 群組的帳號：'
    [docker_relogin]='請重新登入讓 docker 群組生效，之後不需 sudo 即可執行 docker。'

    [agent_linux]='SSH agent 設定僅支援 Ubuntu／Debian Linux 主機。'
    [agent_run_as_user]='agent 階段請以要設定的帳號直接執行，不要對整支腳本使用 sudo。'
    [agent_unsafe_directory]='家目錄或 SSH 目錄須為本人可存取的一般目錄，不能是符號連結：'
    [agent_unsafe_file]='設定檔須為本人可讀寫、無硬連結的一般檔案，不能是符號連結：'
    [agent_markers]='管理區塊標記不完整或重複，已停止並保留設定：'
    [agent_helper_conflict]='既有 helper 不含本專案管理區塊，已保留原檔：'
    [agent_metadata]='無法保留原檔擁有者、群組或權限，已保留原檔：'
    [agent_agent]='無法連線至 SSH agent，請檢查 keychain 與 ssh-agent 的錯誤訊息。'
    [agent_key_name]='私鑰檔名不得為空、. 或 ..，也不得包含路徑或控制字元。'
    [agent_private_key]='私鑰須為登入帳號擁有、可讀的一般檔案，不能是符號連結：'
    [agent_done]='已設定目前帳號的 SSH agent，請重新登入以載入 Bash／Zsh 設定。'
    [agent_keys]='後續 SSH 仍會依設定將使用的私鑰加入 agent；agent 重啟後須重新載入，加密私鑰可能提示保護密語。'
    [zsh_unsafe_directory]='oh-my-zsh 或 Powerlevel10k 目錄須為本人擁有的一般目錄，不能是符號連結：'
    [basecamp_done]='已建立容器 bind source（既有檔案與目錄保留不動）：'
    [basecamp_public_key]='已複製容器登入公鑰：'
    [basecamp_private_key]='已複製容器 Git SSH 私鑰：'
    [zsh_done]='已安裝 zsh、oh-my-zsh 與 Powerlevel10k，並將登入 shell 設為 zsh；重新登入後首次會啟動 p10k 設定精靈，結果存於 ~/.p10k.zsh。'
)

# 各步驟的狀態；步驟成功後回復旗標歸零，失敗時 cleanup 只回復該步驟尚未完成的變更。
SSHD_BIN=''
SSH_SERVICE=''
SSH_WORK_DIR=''
SSH_BACKUP_FILE=''
ssh_restore_required=0
ssh_reload_attempted=0

SUDO_TARGET_USER=''
SUDO_RULE_FILE=''
SUDO_WORK_DIR=''
sudo_rule_created=0

DOCKER_DISTRIBUTION=''
DOCKER_CODENAME=''
DOCKER_ARCHITECTURE=''
DOCKER_WORK_DIR=''

AGENT_LOGIN_FILE=''
AGENT_PRIVATE_KEY_PATH=''
AGENT_WORK_DIR=''
AGENT_TEMP_FILES=()

# 顯示集中管理的錯誤訊息，讓 EXIT 處理必要的回復與清理。
fail() {
    printf '%s%s %s\n' "${MESSAGES[error_prefix]}" "${MESSAGES[$1]}" "${2:-}" >&2
    exit 1
}

# 失敗時只回復尚未完成步驟的變更，並清除所有步驟本次建立的暫存檔。
cleanup() {
    local status=$?
    trap - EXIT HUP INT TERM

    # SSH：還原原檔；若曾嘗試重新載入，同時恢復服務原設定。
    if (( status != 0 && ssh_restore_required )); then
        printf '%s\n' "${MESSAGES[ssh_restoring]}" >&2
        if cp -p -- "${SSH_BACKUP_FILE}" "${SSH_CONFIG_FILE}"; then
            if (( ssh_reload_attempted )); then
                if "${SSHD_BIN}" -t -f "${SSH_CONFIG_FILE}" && systemctl reload "${SSH_SERVICE}"; then
                    printf '%s\n' "${MESSAGES[ssh_restored]}" >&2
                else
                    printf '%s\n' "${MESSAGES[ssh_reload_failed]}" >&2
                fi
            fi
        else
            printf '%s\n' "${MESSAGES[ssh_restore_failed]}" >&2
        fi
    fi

    # sudo：只撤回本次新增的規則，保留所有既有設定。
    if (( status != 0 && sudo_rule_created )); then
        rm -f -- "${SUDO_RULE_FILE}"
        printf '%s\n' "${MESSAGES[sudo_rollback]}" >&2
    fi

    # 暫存檔皆由本次 mktemp 建立，不刪除任何使用者原檔；APT 診斷資訊與既有設定保留。
    if (( ${#AGENT_TEMP_FILES[@]} )); then
        rm -f -- "${AGENT_TEMP_FILES[@]}"
    fi
    local work_dir
    for work_dir in "${SSH_WORK_DIR}" "${SUDO_WORK_DIR}" "${DOCKER_WORK_DIR}" "${AGENT_WORK_DIR}"; do
        if [[ -n "${work_dir}" ]]; then
            rm -rf -- "${work_dir:?}"
        fi
    done
    exit "${status}"
}

# ---------- 步驟 1：SSH 僅允許公鑰登入 ----------

# 僅處理標準設定檔與執行中的 OpenSSH，避免修改未被服務讀取的設定。
ssh_check_prerequisites() {
    [[ -f "${SSH_CONFIG_FILE}" && ! -L "${SSH_CONFIG_FILE}" ]] || fail ssh_config "${SSH_CONFIG_FILE}"

    local command_name main_pid daemon_command
    for command_name in sshd systemctl; do
        command -v "${command_name}" >/dev/null || fail missing_command "${command_name}"
    done
    SSHD_BIN="$(command -v sshd)"

    for SSH_SERVICE in ssh.service sshd.service; do
        if systemctl is-active --quiet "${SSH_SERVICE}"; then
            break
        fi
        SSH_SERVICE=''
    done
    [[ -n "${SSH_SERVICE}" ]] || fail ssh_service

    main_pid="$(systemctl show --property MainPID --value "${SSH_SERVICE}")"
    [[ "${main_pid}" =~ ^[0-9]+$ && "${main_pid}" != 0 ]] || fail ssh_daemon
    [[ "/proc/${main_pid}/exe" -ef "${SSHD_BIN}" ]] || fail ssh_daemon
    daemon_command="$(tr '\0' ' ' < "/proc/${main_pid}/cmdline")"
    # sshd 會改寫程序標題，因此同時辨識分開或合併的短選項。
    if [[ "${daemon_command}" =~ (^|[[:space:]])-[^-[:space:]]*[fo] ]]; then
        fail ssh_custom_config
    fi
    "${SSHD_BIN}" -t -f "${SSH_CONFIG_FILE}"
}

# 以 OpenSSH 自身解讀 Include，保守拒絕可覆寫全域設定的 Match 規則。
ssh_validate_config() {
    local config_file="$1" expected
    "${SSHD_BIN}" -t -f "${config_file}"
    if ! "${SSHD_BIN}" -T -ddd -f "${config_file}" > "${SSH_WORK_DIR}/effective" 2> "${SSH_WORK_DIR}/diagnostics"; then
        cat "${SSH_WORK_DIR}/diagnostics" >&2
        fail ssh_validation
    fi
    if grep -Fq "${SSH_MATCH_DIAGNOSTIC}" "${SSH_WORK_DIR}/diagnostics"; then
        fail ssh_match
    fi
    for expected in "${SSH_POLICY[@]}"; do
        expected="${expected,,}"
        grep -Fxq "${expected}" "${SSH_WORK_DIR}/effective" || fail ssh_policy "${expected}"
    done
}

# 將管理區塊放在 Include 之前，重複執行時先移除舊區塊。
ssh_prepare_config() {
    SSH_WORK_DIR="$(mktemp -d "${SSH_CONFIG_FILE}.key-only.XXXXXX")"
    if ! awk -v begin="${SSH_BLOCK_BEGIN}" -v end="${SSH_BLOCK_END}" '
        $0 == begin { if (managed) exit 1; managed = 1; next }
        $0 == end { if (!managed) exit 1; managed = 0; next }
        !managed { print }
        END { if (managed) exit 1 }
    ' "${SSH_CONFIG_FILE}" > "${SSH_WORK_DIR}/original"; then
        fail ssh_block
    fi

    {
        printf '%s\n' "${SSH_BLOCK_BEGIN}" "${SSH_POLICY[@]}" "${SSH_BLOCK_END}"
        cat "${SSH_WORK_DIR}/original"
    } > "${SSH_WORK_DIR}/candidate"
    ssh_validate_config "${SSH_WORK_DIR}/candidate"
}

# 備份後保留原檔的 inode、擁有者與權限，再驗證實際設定並重新載入。
ssh_apply_config() {
    SSH_BACKUP_FILE="$(mktemp "${SSH_CONFIG_FILE}.bak.XXXXXX")"
    cp -p -- "${SSH_CONFIG_FILE}" "${SSH_BACKUP_FILE}"
    printf '%s %s\n' "${MESSAGES[ssh_backup]}" "${SSH_BACKUP_FILE}"

    ssh_restore_required=1
    cat "${SSH_WORK_DIR}/candidate" > "${SSH_CONFIG_FILE}"
    ssh_validate_config "${SSH_CONFIG_FILE}"
    ssh_reload_attempted=1
    systemctl reload "${SSH_SERVICE}"
    ssh_restore_required=0
    printf '%s\n' "${MESSAGES[ssh_done]}" "${MESSAGES[ssh_verify]}"
}

# ---------- 步驟 2：sudo 免密碼 ----------

# 僅接受既有標準帳號與已啟用 drop-in 目錄的 Linux sudoers。
sudo_check_prerequisites() {
    local command_name
    for command_name in sudo visudo runuser; do
        command -v "${command_name}" >/dev/null || fail missing_command "${command_name}"
    done

    id -u -- "${SUDO_TARGET_USER}" >/dev/null || fail sudo_unknown_user "${SUDO_TARGET_USER}"
    SUDO_RULE_FILE="${SUDOERS_DIR}/${SUDO_RULE_PREFIX}${SUDO_TARGET_USER}${SUDO_RULE_SUFFIX}"

    [[ -f "${SUDOERS_FILE}" && ! -L "${SUDOERS_FILE}" &&
       -d "${SUDOERS_DIR}" && ! -L "${SUDOERS_DIR}" ]] || fail sudo_config
    [[ ! -L "${SUDO_RULE_FILE}" && ( ! -e "${SUDO_RULE_FILE}" || -f "${SUDO_RULE_FILE}" ) ]] || fail sudo_conflict "${SUDO_RULE_FILE}"
    grep -Eq "${SUDO_INCLUDEDIR_PATTERN}" "${SUDOERS_FILE}" || fail sudo_includedir
    visudo -c
}

# 候選檔放在含句點的暫存目錄中，通過檢查前不會被 sudoers 載入。
sudo_prepare_rule() {
    SUDO_WORK_DIR="$(mktemp -d "${SUDO_TEMP_TEMPLATE}")"
    printf '%s %s\n' "${SUDO_TARGET_USER}" "${SUDO_RULE_SPEC}" > "${SUDO_WORK_DIR}/rule"
    chown root:root "${SUDO_WORK_DIR}/rule"
    chmod "${SUDOERS_MODE}" "${SUDO_WORK_DIR}/rule"
    visudo -c -f "${SUDO_WORK_DIR}/rule"

    if [[ -e "${SUDO_RULE_FILE}" ]]; then
        cmp -s -- "${SUDO_WORK_DIR}/rule" "${SUDO_RULE_FILE}" || fail sudo_conflict "${SUDO_RULE_FILE}"
    fi
}

# 以同一檔案系統的原子移動安裝，再以目標帳號驗證真正的免密碼執行。
sudo_apply_rule() {
    if [[ ! -e "${SUDO_RULE_FILE}" ]]; then
        sudo_rule_created=1
        mv -T -- "${SUDO_WORK_DIR}/rule" "${SUDO_RULE_FILE}"
    fi

    visudo -c
    [[ "$(runuser -u "${SUDO_TARGET_USER}" -- sudo -k -n -- id -u)" == 0 ]] || fail sudo_verification
    sudo_rule_created=0
    printf '%s %s\n' "${MESSAGES[sudo_done]}" "${SUDO_TARGET_USER}"
    printf '%s %s\n' "${MESSAGES[sudo_rule_file]}" "${SUDO_RULE_FILE}"
}

# ---------- 步驟 3：主機時區 ----------

# 以 timedatectl 設定時區並顯示讀回結果；遠端不支援該時區時由 timedatectl 回報錯誤。
tz_apply() {
    local time_zone="$1" current
    command -v timedatectl >/dev/null || fail missing_command timedatectl
    timedatectl set-timezone "${time_zone}"
    current="$(timedatectl show --property=Timezone --value)"
    printf '%s %s\n' "${MESSAGES[tz_done]}" "${current}"
}

# ---------- 步驟 4：Git 與 Docker ----------

# 在修改系統前，確認發行版、服務管理器、套件與來源設定皆可安全安裝。
docker_check_prerequisites() {
    local command_name
    for command_name in uname apt-get dpkg dpkg-query systemctl install mktemp rm cmp usermod; do
        command -v "${command_name}" >/dev/null || fail missing_command "${command_name}"
    done
    [[ -r "${OS_RELEASE_FILE}" ]] || fail docker_os_release "${OS_RELEASE_FILE}"

    # 此檔案由 Linux 發行版提供，不屬於專案原始碼。
    # shellcheck source=/dev/null
    . "${OS_RELEASE_FILE}"
    DOCKER_DISTRIBUTION="${ID:-}"
    case "${DOCKER_DISTRIBUTION}" in
        ubuntu) DOCKER_CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}" ;;
        debian) DOCKER_CODENAME="${VERSION_CODENAME:-}" ;;
        *) fail docker_distribution "${DOCKER_DISTRIBUTION}" ;;
    esac
    [[ "${DOCKER_CODENAME}" =~ ${DOCKER_CODENAME_PATTERN} ]] || fail docker_codename
    DOCKER_ARCHITECTURE="$(dpkg --print-architecture)"
    systemctl show-environment >/dev/null || fail docker_systemd

    [[ -d "${APT_SOURCE_DIR}" && ! -L "${APT_SOURCE_DIR}" ]] || fail docker_source_directory "${APT_SOURCE_DIR}"
    [[ ! -L "${DOCKER_KEYRING_DIR}" && ( ! -e "${DOCKER_KEYRING_DIR}" || -d "${DOCKER_KEYRING_DIR}" ) ]] || fail docker_existing_path "${DOCKER_KEYRING_DIR}"

    local target_path
    for target_path in "${DOCKER_KEYRING_FILE}" "${DOCKER_SOURCE_FILE}"; do
        [[ ! -L "${target_path}" && ( ! -e "${target_path}" || -f "${target_path}" ) ]] || fail docker_existing_path "${target_path}"
    done

    local package_statuses package_name
    local -a conflicts=()
    package_statuses="$(dpkg-query -W -f="${DOCKER_PACKAGE_STATUS_FORMAT}")"
    package_statuses=$'\n'"${package_statuses}"$'\n'
    for package_name in "${DOCKER_CONFLICTING_PACKAGES[@]}"; do
        if [[ "${package_statuses}" == *$'\n'"${package_name}"$'\t'"${DOCKER_INSTALLED_STATUS}"$'\n'* ]]; then
            conflicts+=("${package_name}")
        fi
    done
    [[ ${#conflicts[@]} -eq 0 ]] || fail docker_conflicting_packages "${conflicts[*]}"

    # 僅管理標準 docker.sources；不猜測或自動改寫其他來源檔的合併方式。
    local source_file source_line
    for source_file in "${APT_SOURCE_FILE}" "${APT_SOURCE_DIR}/"*.list "${APT_SOURCE_DIR}/"*.sources; do
        [[ "${source_file}" != "${DOCKER_SOURCE_FILE}" && -f "${source_file}" ]] || continue
        while IFS= read -r source_line || [[ -n "${source_line}" ]]; do
            if [[ "${source_line}" =~ ${DOCKER_SOURCE_COMMENT_PATTERN} ]]; then
                continue
            fi
            if [[ "${source_line}" == *"${DOCKER_REPOSITORY_MARKER}"* ]]; then
                fail docker_other_source "${source_file}"
            fi
        done < "${source_file}"
    done
}

# 比對完整來源內容，不覆寫使用者自行調整的 Docker 倉庫設定。
docker_prepare_repository() {
    DOCKER_WORK_DIR="$(mktemp -d "${DOCKER_TEMP_TEMPLATE}")"
    # shellcheck disable=SC2059 # 格式字串為集中管理的來源範本常數。
    printf "${DOCKER_SOURCE_TEMPLATE}" \
        "${DOCKER_REPOSITORY_URL}" "${DOCKER_DISTRIBUTION}" "${DOCKER_CODENAME}" \
        "${DOCKER_ARCHITECTURE}" "${DOCKER_KEYRING_FILE}" > "${DOCKER_WORK_DIR}/docker.sources"

    if [[ -e "${DOCKER_SOURCE_FILE}" ]]; then
        cmp -s -- "${DOCKER_WORK_DIR}/docker.sources" "${DOCKER_SOURCE_FILE}" || fail docker_source_conflict "${DOCKER_SOURCE_FILE}"
    fi
}

# 使用官方 stable 倉庫，禁止 APT 自動移除套件，下載成功後才更新金鑰。
docker_install_packages() {
    apt-get update
    apt-get install -y --no-remove "${DOCKER_PREREQUISITE_PACKAGES[@]}"
    curl -fsSL "${DOCKER_REPOSITORY_URL}/${DOCKER_DISTRIBUTION}/gpg" -o "${DOCKER_WORK_DIR}/docker.asc"
    install -m "${DOCKER_DIRECTORY_MODE}" -d "${DOCKER_KEYRING_DIR}"
    install -m "${DOCKER_CONFIG_FILE_MODE}" -- "${DOCKER_WORK_DIR}/docker.asc" "${DOCKER_KEYRING_FILE}"
    if [[ ! -e "${DOCKER_SOURCE_FILE}" ]]; then
        install -m "${DOCKER_CONFIG_FILE_MODE}" -- "${DOCKER_WORK_DIR}/docker.sources" "${DOCKER_SOURCE_FILE}"
    fi

    apt-get update
    apt-get install -y --no-remove "${DOCKER_PACKAGES[@]}"
    systemctl enable --now "${DOCKER_SERVICE}"
    systemctl is-active --quiet "${DOCKER_SERVICE}" || fail docker_service
    # docker 群組等同 root 權限；此帳號已於步驟 2 取得免密碼 sudo，不額外擴大權限。
    usermod -aG "${DOCKER_GROUP}" "${SUDO_TARGET_USER}"
}

# 明確使用本機 socket，避免既有 Docker 環境變數讓驗證連到其他主機。
docker_show_versions() {
    git --version
    docker --host "${DOCKER_SOCKET}" compose version
    printf '%s ' "${MESSAGES[docker_server_version]}"
    docker --host "${DOCKER_SOCKET}" version --format "${DOCKER_SERVER_VERSION_FORMAT}"
    printf '%s %s\n' "${MESSAGES[docker_done]}" "${SUDO_TARGET_USER}"
    printf '%s\n' "${MESSAGES[docker_relogin]}"
}

# ---------- 步驟 5：SSH agent ----------

# 拒絕不安全路徑與殘缺標記，確保所有目標通過後才安裝或寫入設定。
agent_check_target() {
    local target="$1" begin="${2:-${AGENT_BLOCK_BEGIN}}" end="${3:-${AGENT_BLOCK_END}}"
    [[ ! -L "${target}" ]] || fail agent_unsafe_file "${target}"
    [[ -e "${target}" ]] || return 0
    [[ -f "${target}" && -O "${target}" && -r "${target}" && -w "${target}" &&
       "$(stat -c %h -- "${target}")" == 1 ]] || fail agent_unsafe_file "${target}"
    awk -v begin="${begin}" -v end="${end}" '
        $0 == begin { if (started || finished) exit 1; started = 1; next }
        $0 == end { if (!started || finished) exit 1; finished = 1 }
        END { if (started != finished) exit 1 }
    ' "${target}" || fail agent_markers "${target}"
}

# 僅接受目前帳號的標準家目錄與 Ubuntu／Debian，保留既有 Bash login 檔案優先順序。
agent_check_prerequisites() {
    [[ -r "${OS_RELEASE_FILE}" ]] || fail agent_linux
    [[ ${EUID} -ne 0 || -z "${SUDO_USER:-}" || "${SUDO_USER}" == root ]] || fail agent_run_as_user
    # 此檔案由 Linux 發行版提供，不屬於專案原始碼。
    # shellcheck source=/dev/null
    . "${OS_RELEASE_FILE}"
    [[ "${ID:-}" == ubuntu || "${ID:-}" == debian ]] || fail agent_linux

    local command_name directory target
    for command_name in apt-get awk stat mktemp cp install mv cmp grep getent cut chsh; do
        command -v "${command_name}" >/dev/null || fail missing_command "${command_name}"
    done
    if [[ ${EUID} -ne 0 ]]; then
        command -v sudo >/dev/null || fail missing_command sudo
    fi
    for directory in "${HOME}" "${AGENT_SSH_DIR}" "${HOME}/.keychain"; do
        [[ ! -L "${directory}" ]] || fail agent_unsafe_directory "${directory}"
        if [[ -e "${directory}" ]]; then
            [[ -d "${directory}" && -O "${directory}" && -r "${directory}" &&
               -w "${directory}" && -x "${directory}" ]] || fail agent_unsafe_directory "${directory}"
        fi
    done
    [[ -d "${HOME}" ]] || fail agent_unsafe_directory "${HOME}"
    if [[ $# -eq 1 ]]; then
        [[ -n "$1" && "$1" != . && "$1" != .. && "$1" != */* &&
           "$1" != *\\* && "$1" != *[[:cntrl:]]* ]] || fail agent_key_name
        AGENT_PRIVATE_KEY_PATH="${AGENT_SSH_DIR}/$1"
        [[ ! -L "${AGENT_PRIVATE_KEY_PATH}" && -f "${AGENT_PRIVATE_KEY_PATH}" &&
           -O "${AGENT_PRIVATE_KEY_PATH}" && -r "${AGENT_PRIVATE_KEY_PATH}" ]] || fail agent_private_key "${AGENT_PRIVATE_KEY_PATH}"
    fi

    if [[ -e "${HOME}/.bash_profile" || -L "${HOME}/.bash_profile" ]]; then
        AGENT_LOGIN_FILE="${HOME}/.bash_profile"
    elif [[ -e "${HOME}/.bash_login" || -L "${HOME}/.bash_login" ]]; then
        AGENT_LOGIN_FILE="${HOME}/.bash_login"
    else
        AGENT_LOGIN_FILE="${HOME}/.profile"
    fi
    for target in "${HOME}/.bashrc" "${AGENT_LOGIN_FILE}" "${HOME}/.zshrc" "${AGENT_SSH_DIR}/config" "${AGENT_HELPER_FILE}"; do
        agent_check_target "${target}"
    done
    agent_check_target "${HOME}/.zshrc" "${ZSH_BLOCK_BEGIN}" "${ZSH_BLOCK_END}"
    for directory in "${OMZ_DIR}" "${P10K_DIR}"; do
        [[ ! -L "${directory}" ]] || fail zsh_unsafe_directory "${directory}"
        [[ ! -e "${directory}" || ( -d "${directory}" && -O "${directory}" ) ]] || fail zsh_unsafe_directory "${directory}"
    done
    if [[ -f "${AGENT_HELPER_FILE}" ]]; then
        grep -Fxq -- "${AGENT_BLOCK_BEGIN}" "${AGENT_HELPER_FILE}" || fail agent_helper_conflict "${AGENT_HELPER_FILE}"
    fi
}

# 使用同目錄暫存檔替換，保留原檔的 mode、owner 與管理區塊以外內容。
agent_write_managed_block() {
    local target="$1" block_file="$2" begin="${3:-${AGENT_BLOCK_BEGIN}}" end="${4:-${AGENT_BLOCK_END}}"
    local candidate source='/dev/null'
    candidate="$(mktemp "${target}.basecamp.XXXXXX")"
    AGENT_TEMP_FILES+=("${candidate}")
    if [[ -f "${target}" ]]; then
        cp -p -- "${target}" "${candidate}"
        source="${target}"
    fi
    awk -v begin="${begin}" -v end="${end}" -v block_file="${block_file}" '
        function print_block( line) {
            while ((getline line < block_file) > 0) print line
            close(block_file)
        }
        $0 == begin { print_block(); managed = 1; found = 1; next }
        $0 == end { managed = 0; next }
        !managed { print }
        END { if (!found) { if (NR) print ""; print_block() } }
    ' "${source}" > "${candidate}"
    if [[ -f "${target}" ]] && cmp -s -- "${candidate}" "${target}"; then
        return 0
    fi
    if [[ -f "${target}" ]]; then
        [[ "$(stat -c "${AGENT_FILE_METADATA_FORMAT}" -- "${target}")" == "$(stat -c "${AGENT_FILE_METADATA_FORMAT}" -- "${candidate}")" ]] || fail agent_metadata "${target}"
    fi
    mv -T -- "${candidate}" "${target}"
}

# 不載入私鑰；只有沒有可連線的 agent 時才啟動 keychain，保留轉發與空 agent。
agent_ensure_agent() {
    local status keychain_environment
    if ssh-add -l >/dev/null 2>&1; then
        return 0
    else
        status=$?
    fi
    [[ "${status}" == 1 ]] && return 0
    [[ "${status}" == 2 ]] || fail agent_agent
    keychain_environment="$(SHELL=/bin/sh keychain --eval --quiet --noask)"
    eval "${keychain_environment}"
    if ssh-add -l >/dev/null 2>&1; then
        return 0
    else
        [[ $? == 1 ]] || fail agent_agent
    fi
}

# 安裝 keychain，寫入 helper、Bash／Zsh 與 SSH 設定的管理區塊，再視需要載入私鑰。
agent_configure() {
    local -a package_command=(apt-get)
    if [[ ${EUID} -ne 0 ]]; then
        package_command=(sudo apt-get)
    fi
    "${package_command[@]}" update
    "${package_command[@]}" install -y --no-remove "${AGENT_PACKAGES[@]}"

    [[ -d "${AGENT_SSH_DIR}" ]] || mkdir -m "${AGENT_DIRECTORY_MODE}" -- "${AGENT_SSH_DIR}"
    AGENT_WORK_DIR="$(mktemp -d "${HOME}/.setup-linux-cli-agent.XXXXXX")"
    cat > "${AGENT_WORK_DIR}/helper" <<'EOF'
# BEGIN basecamp-ssh-agent
case $- in
    *i*) ;;
    *) return 0 ;;
esac
# ssh-add 的 0 與 1 都表示 agent 可用，只有 2 才需要建立連線。
if ssh-add -l >/dev/null 2>&1; then
    return 0
else
    case $? in
        1) return 0 ;;
        2) ;;
        *) return 1 ;;
    esac
fi
basecamp_keychain_environment="$(SHELL=/bin/sh keychain --eval --quiet --noask)" || return
eval "${basecamp_keychain_environment}"
unset basecamp_keychain_environment
# END basecamp-ssh-agent
EOF
    cat > "${AGENT_WORK_DIR}/shell" <<'EOF'
# BEGIN basecamp-ssh-agent
case $- in
    *i*) . "$HOME/.ssh/basecamp-ssh-agent.sh" ;;
esac
# END basecamp-ssh-agent
EOF
    cat > "${AGENT_WORK_DIR}/ssh" <<'EOF'
# BEGIN basecamp-ssh-agent
Host *
    AddKeysToAgent yes
# END basecamp-ssh-agent
EOF

    agent_write_managed_block "${AGENT_HELPER_FILE}" "${AGENT_WORK_DIR}/helper"
    agent_write_managed_block "${HOME}/.bashrc" "${AGENT_WORK_DIR}/shell"
    agent_write_managed_block "${AGENT_LOGIN_FILE}" "${AGENT_WORK_DIR}/shell"
    agent_write_managed_block "${HOME}/.zshrc" "${AGENT_WORK_DIR}/shell"
    agent_write_managed_block "${AGENT_SSH_DIR}/config" "${AGENT_WORK_DIR}/ssh"
    agent_ensure_agent
    if [[ -n "${AGENT_PRIVATE_KEY_PATH}" ]]; then
        ssh-add "${AGENT_PRIVATE_KEY_PATH}"
    fi
    printf '%s\n' "${MESSAGES[agent_done]}" "${MESSAGES[agent_keys]}"
}

# 目錄已存在即視為已安裝；先 clone 至暫存目錄再搬移，避免中斷時留下殘缺目錄。
zsh_clone() {
    local url="$1" target="$2" staging="${AGENT_WORK_DIR}/clone"
    [[ ! -e "${target}" ]] || return 0
    git clone --depth=1 -- "${url}" "${staging}"
    mv -T -- "${staging}" "${target}"
}

# 安裝 oh-my-zsh 與 Powerlevel10k、寫入 ~/.zshrc 管理區塊，並將登入 shell 改為 zsh。
zsh_configure() {
    zsh_clone "${OMZ_REPOSITORY_URL}" "${OMZ_DIR}"
    zsh_clone "${P10K_REPOSITORY_URL}" "${P10K_DIR}"

    # ~/.p10k.zsh 不存在時，p10k 會在首次互動登入啟動設定精靈；該行寫法與精靈產生的相同，避免重複追加。
    cat > "${AGENT_WORK_DIR}/zsh" <<'EOF'
# BEGIN basecamp-zsh-theme
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"
plugins=(git)
source "$ZSH/oh-my-zsh.sh"
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
# END basecamp-zsh-theme
EOF
    agent_write_managed_block "${HOME}/.zshrc" "${AGENT_WORK_DIR}/zsh" "${ZSH_BLOCK_BEGIN}" "${ZSH_BLOCK_END}"

    local user zsh_path
    user="$(id -un)"
    zsh_path="$(command -v zsh)"
    if [[ "$(getent passwd "${user}" | cut -d: -f7)" != "${zsh_path}" ]]; then
        if [[ ${EUID} -eq 0 ]]; then
            chsh -s "${zsh_path}" "${user}"
        else
            sudo chsh -s "${zsh_path}" "${user}"
        fi
    fi
    printf '%s\n' "${MESSAGES[zsh_done]}"
}

# 建立 Compose 要求預先存在的 bind source；只補缺少的項目，不覆寫既有資料。
# 新建項目受 agent 階段 umask 限制僅擁有者可存取，容器 developer（UID 1000）須為同一擁有者。
basecamp_prepare() {
    mkdir -p -- "${BASECAMP_DIRECTORIES[@]}"
    [[ -e "${BASECAMP_CLAUDE_JSON}" ]] || printf '%s\n' "${BASECAMP_EMPTY_JSON}" > "${BASECAMP_CLAUDE_JSON}"

    # 容器登入沿用主機登入的同一組金鑰；同名公鑰已存在時保留原檔。
    local public_key="${AGENT_PRIVATE_KEY_PATH}.pub" target
    if [[ -n "${AGENT_PRIVATE_KEY_PATH}" && -f "${public_key}" ]]; then
        target="${BASECAMP_SSH_DIR}/${public_key##*/}"
        if [[ ! -e "${target}" ]]; then
            cp -- "${public_key}" "${target}"
            printf '%s %s\n' "${MESSAGES[basecamp_public_key]}" "${target}"
        fi
    fi

    # 容器內 keychain 與 Git SSH 依 IdentityFile 檔名載入私鑰；同名私鑰已存在時保留原檔。
    if [[ -n "${AGENT_PRIVATE_KEY_PATH}" ]]; then
        target="${BASECAMP_SSH_DIR}/${AGENT_PRIVATE_KEY_PATH##*/}"
        if [[ ! -e "${target}" ]]; then
            install -m 0600 -- "${AGENT_PRIVATE_KEY_PATH}" "${target}"
            printf '%s %s\n' "${MESSAGES[basecamp_private_key]}" "${target}"
        fi
    fi
    printf '%s %s\n' "${MESSAGES[basecamp_done]}" "${BASECAMP_DIR}"
}

# ---------- 階段入口 ----------

# root 階段：先檢查引數格式，再依序執行四個系統步驟；檔案權限均由各步驟明確設定。
run_system_stage() {
    [[ $# -eq 2 ]] || fail usage
    [[ ${EUID} -eq 0 ]] || fail root
    export PATH="${PATH}:/usr/sbin:/sbin"
    SUDO_TARGET_USER="$1"
    local time_zone="$2"
    [[ "${SUDO_TARGET_USER}" =~ ${USERNAME_PATTERN} ]] || fail username "${SUDO_TARGET_USER}"
    [[ "${time_zone}" =~ ${TZ_PATTERN} ]] || fail time_zone "${time_zone}"

    printf '%s\n' "${MESSAGES[step_ssh]}"
    ssh_check_prerequisites
    ssh_prepare_config
    ssh_apply_config

    printf '%s\n' "${MESSAGES[step_sudo]}"
    sudo_check_prerequisites
    sudo_prepare_rule
    sudo_apply_rule

    printf '%s\n' "${MESSAGES[step_tz]}"
    tz_apply "${time_zone}"

    printf '%s\n' "${MESSAGES[step_docker]}"
    docker_check_prerequisites
    docker_prepare_repository
    docker_install_packages
    docker_show_versions
}

# 登入帳號階段：使用者設定必須由本人寫入，只有 apt 安裝時提權。
run_agent_stage() {
    [[ $# -le 1 ]] || fail usage
    umask "${AGENT_UMASK}"
    printf '%s\n' "${MESSAGES[step_agent]}"
    agent_check_prerequisites "$@"
    agent_configure
    zsh_configure
    basecamp_prepare
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[[ $# -ge 1 ]] || fail usage
[[ "$(uname -s)" == Linux ]] || fail linux
stage="$1"
shift
case "${stage}" in
    "${STAGE_SYSTEM}") run_system_stage "$@" ;;
    "${STAGE_AGENT}") run_agent_stage "$@" ;;
    *) fail usage ;;
esac
