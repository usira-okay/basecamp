#!/usr/bin/env bash

set -Eeuo pipefail

readonly DEV_USER="${DEV_USER:-developer}"
readonly DEV_HOME="/home/${DEV_USER}"
readonly HOST_SSH_DIR="${HOST_SSH_DIR:-/mnt/host-ssh}"
readonly RUNTIME_SSH_DIR="${DEV_HOME}/.ssh"
readonly CONFIG_DIR="${DOCKER_CONFIG_DIR:-/mnt/docker-config}"
readonly SHARED_CONFIG_DIR="${SHARED_CONFIG_DIR:-/mnt/shared-config}"
readonly ENTRYPOINT_TARGET="/usr/local/bin/entrypoint.sh"
readonly AUTHORIZED_KEYS_DIR="/etc/ssh/authorized_keys"
readonly AUTHORIZED_KEYS_FILE="${AUTHORIZED_KEYS_DIR}/${DEV_USER}"
readonly WORKSPACE_ROOT="/workspace"
readonly DOCKER_SOCKET="/var/run/docker.sock"
readonly SSH_START_ARGUMENT="--start-sshd"
readonly PRESERVED_ENV="DEV_USER,DOCKER_CONFIG_DIR,SHARED_CONFIG_DIR,HOST_SSH_DIR,LANG,LC_ALL,LANGUAGE,LC_CTYPE,TZ,GIT_USER_NAME,GIT_USER_EMAIL,GIT_SSH_KEY_NAME,GIT_WORK_DIR,GIT_WORK_USER_NAME,GIT_WORK_USER_EMAIL,GIT_WORK_SSH_KEY_NAME,GIT_WORK_SSH_HOSTS,PRIVATE_NUGET_SOURCES,NUGET_USERNAME,NUGET_PASSWORD"
readonly DEV_PATH="${DEV_HOME}/.nvm/current/bin:${DEV_HOME}/.cargo/bin:${DEV_HOME}/.local/bin:/opt/dotnet:${PATH}"
readonly SOCKET_GROUP_WRITE_MODE=0020
readonly LAZYPROCESS_DIRECTORY_MODE=700
readonly SSH_KEY_NAME_PATTERN='^[A-Za-z0-9._-]+$'
readonly SSH_HOST_PATTERN='^[A-Za-z0-9._*-]+$'
readonly -a RESERVED_SSH_FILENAMES=(
    "authorized_keys"
    "authorized_keys2"
    "config"
    "config-work"
    "known_hosts"
    "known_hosts2"
    "environment"
    "rc"
)
readonly DIRECTORY_ACCESS_ERROR="開發者無法讀寫或進入目錄，請先在主機配置對應 UID/GID 或 ACL："
readonly CONFIG_FILE_ACCESS_ERROR="工具設定必須是開發者可讀寫的檔案："
readonly SOCKET_ACCESS_ERROR="開發者無法使用 Docker socket；請檢查來源及群組權限，入口不會修改主機 socket："
readonly LAZYPROCESS_DIRECTORY_ERROR="LazyProcess 資料目錄必須是 ${DEV_USER}:${DEV_USER} 擁有且權限為 ${LAZYPROCESS_DIRECTORY_MODE} 的實體目錄："

fail() {
    printf 'container startup failed: %s\n' "$*" >&2
    exit 1
}

run_as_root() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo -n "$@"
    fi
}

## 以開發者身分檢查或操作資料，讓 root 階段也使用實際登入者的權限。
run_as_developer() {
    if [[ "$(id -un)" == "${DEV_USER}" ]]; then
        "$@"
    else
        sudo -n -H -u "${DEV_USER}" -- "$@"
    fi
}

## 驗證目錄可讀寫與搜尋，保留掛載來源原有的擁有者及模式。
validate_config_directory() {
    local directory="$1"
    if [[ ! -d "${directory}" ]] \
        || ! run_as_developer test -r "${directory}" \
        || ! run_as_developer test -w "${directory}" \
        || ! run_as_developer test -x "${directory}"; then
        fail "${DIRECTORY_ACCESS_ERROR} '${directory}' (${DEV_USER}=$(id -u "${DEV_USER}"):$(id -g "${DEV_USER}"))"
    fi
}

## LazyProcess 需要自行 chmod；只初始化私有資料根目錄，保留既有子項。
configure_lazyprocess_directory() {
    local directory="$1"
    [[ ! -L "${directory}" ]] || fail "${LAZYPROCESS_DIRECTORY_ERROR} '${directory}'"
    run_as_root install -d -m "${LAZYPROCESS_DIRECTORY_MODE}" \
        -o "${DEV_USER}" -g "${DEV_USER}" -- "${directory}"

    local actual_permissions
    actual_permissions="$(stat -c '%U:%G:%a' -- "${directory}")"
    [[ "${actual_permissions}" == "${DEV_USER}:${DEV_USER}:${LAZYPROCESS_DIRECTORY_MODE}" ]] \
        || fail "${LAZYPROCESS_DIRECTORY_ERROR} '${directory}' (實際 ${actual_permissions})"
}

## 初始化內部目錄與 LazyProcess 私有目錄，其餘主機設定僅驗證存取權。
configure_ai_config_dirs() {
    # .config 是容器內部父目錄；平台 Compose 僅掛載它的子目錄。
    run_as_root install -d -m 0755 -o "${DEV_USER}" -g "${DEV_USER}" "${DEV_HOME}/.config"
    configure_lazyprocess_directory "${DEV_HOME}/.config/lazyprocess"

    local directory
    local -a config_directories=(
        "${DEV_HOME}/.copilot" \
        "${DEV_HOME}/.codex" \
        "${DEV_HOME}/.claude" \
        "${DEV_HOME}/.gemini" \
        "${DEV_HOME}/.agents" \
        "${DEV_HOME}/.config/powerlevel10k" \
        "${DEV_HOME}/.config/gh" \
        "${DEV_HOME}/.config/busyprocess" \
        "${DEV_HOME}/.config/lazyprocess"
    )
    for directory in "${config_directories[@]}"; do
        [[ -d "${directory}" ]] || mkdir -p "${directory}"
        validate_config_directory "${directory}"
    done

    # 這兩個路徑由 Docker named volumes 管理，不是主機設定的 bind mount。
    run_as_root install -d -m 0755 -o "${DEV_USER}" -g "${DEV_USER}" \
        "${DEV_HOME}/.codex/packages" "${DEV_HOME}/.codex/tmp"
    for directory in "${DEV_HOME}/.gemini/config" "${DEV_HOME}/.gemini/antigravity-cli/skills"; do
        [[ -d "${directory}" ]] || mkdir -p "${directory}"
        validate_config_directory "${directory}"
    done

    local claude_json="${DEV_HOME}/.claude.json"
    [[ -f "${claude_json}" && -r "${claude_json}" && -w "${claude_json}" ]] \
        || fail "${CONFIG_FILE_ACCESS_ERROR} '${claude_json}'"
    python3 -m json.tool "${claude_json}" >/dev/null
}

configure_acp_tools() {
    local nvm_dir="${1:-${DEV_HOME}/.nvm}"

    # 確保 NVM default-packages 存在，使日後透過 nvm install 安裝的 Node 版本亦自動包含
    local default_packages_file="${nvm_dir}/default-packages"
    if [[ -d "${nvm_dir}" ]]; then
        local pkg
        for pkg in "@agentclientprotocol/codex-acp" "@agentclientprotocol/claude-agent-acp"; do
            if [[ ! -f "${default_packages_file}" ]] || ! grep -Fxq "${pkg}" "${default_packages_file}"; then
                printf '%s\n' "${pkg}" >> "${default_packages_file}"
            fi
        done
    fi

    # 檢查所有已安裝的 Node 版本是否缺少 ACP 工具；若缺少則補齊安裝
    if [[ -s "${nvm_dir}/nvm.sh" ]]; then
        local node_dir version_name
        for node_dir in "${nvm_dir}/versions/node/"*; do
            [[ -d "${node_dir}" ]] || continue
            version_name="${node_dir##*/}"
            local -a missing_for_ver=()
            [[ -x "${node_dir}/bin/codex-acp" ]] || missing_for_ver+=("@agentclientprotocol/codex-acp")
            [[ -x "${node_dir}/bin/claude-agent-acp" ]] || missing_for_ver+=("@agentclientprotocol/claude-agent-acp")

            if (( ${#missing_for_ver[@]} > 0 )); then
                printf 'installing missing ACP tools for Node %s: %s\n' "${version_name}" "${missing_for_ver[*]}"
                (
                    source "${nvm_dir}/nvm.sh"
                    nvm use --silent "${version_name}" >/dev/null
                    npm install -g "${missing_for_ver[@]}"
                ) || printf 'warning: failed to install ACP tools for Node %s\n' "${version_name}" >&2
            fi
        done
    elif command -v npm >/dev/null 2>&1; then
        local -a missing_packages=()
        command -v codex-acp >/dev/null 2>&1 || missing_packages+=("@agentclientprotocol/codex-acp")
        command -v claude-agent-acp >/dev/null 2>&1 || missing_packages+=("@agentclientprotocol/claude-agent-acp")

        if (( ${#missing_packages[@]} > 0 )); then
            printf 'installing missing ACP tools: %s\n' "${missing_packages[*]}"
            npm install -g "${missing_packages[@]}" || \
                printf 'warning: failed to install ACP tools: %s\n' "${missing_packages[*]}" >&2
        fi
    fi
}

sync_antigravity_skills() {
    local src="${DEV_HOME}/.agents/skills"
    local dest="${DEV_HOME}/.gemini/antigravity-cli/skills"

    if [[ ! -d "${src}" ]] || [[ -z "$(ls -A "${src}" 2>/dev/null)" ]]; then
        printf 'warning: %s is missing or empty, skipping sync to %s\n' "${src}" "${dest}" >&2
        return 0
    fi

    mkdir -p "${dest}"
    rm -rf "${dest:?}"/* "${dest:?}"/.[!.]* "${dest:?}"/..?* 2>/dev/null || true
    cp -a "${src}"/* "${dest}/"
    if compgen -G "${src}/.[!.]*" >/dev/null; then
        cp -a "${src}"/.[!.]* "${dest}/"
    fi
    printf 'synchronized skills from %s to %s\n' "${src}" "${dest}"
}

## 解析 shared/ai-skills.json 清單並驗證結構，輸出每行一筆 "repo|skill1 skill2"。
load_shared_skill_entries() {
    local manifest_path="${1:-${SHARED_CONFIG_DIR}/ai-skills.json}"
    [[ -f "${manifest_path}" ]] || fail "required shared skills manifest '${manifest_path}' is not mounted"

    python3 -c '
import json
import sys

path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception as exc:
    sys.stderr.write(f"failed to parse JSON: {exc}\n")
    sys.exit(1)

if not isinstance(data, list) or not data:
    sys.stderr.write("skills manifest must be a non-empty JSON array\n")
    sys.exit(1)

for item in data:
    if not isinstance(item, dict):
        sys.exit(1)
    repo = item.get("repo")
    skills = item.get("skills")
    if not isinstance(repo, str) or not repo.strip() or "|" in repo:
        sys.exit(1)
    if not isinstance(skills, list) or not skills:
        sys.exit(1)
    cleaned = []
    for skill in skills:
        if not isinstance(skill, str) or not skill.strip() or any(ch.isspace() for ch in skill):
            sys.exit(1)
        cleaned.append(skill)
    joined = " ".join(cleaned)
    print(f"{repo}|{joined}")
' "${manifest_path}" || fail "invalid shared skills manifest '${manifest_path}'"
}

configure_skills() {
    # 統一使用 skills CLI（https://github.com/vercel-labs/skills）安裝 skill，清單來源為 shared/ai-skills.json。
    local -a target_agents=(claude-code codex github-copilot)
    local parsed_entries
    parsed_entries="$(load_shared_skill_entries "${SHARED_CONFIG_DIR}/ai-skills.json")"

    local -a skill_entries=()
    readarray -t skill_entries <<<"${parsed_entries}"

    command -v npx >/dev/null 2>&1 || return 0

    # 只查詢一次已安裝的 skills 清單並快取，避免對同一個來源重複查詢
    local installed_json
    installed_json="$(npx -y skills list --json -g 2>/dev/null)" || installed_json="[]"
    [[ -n "${installed_json}" ]] || installed_json="[]"

    local entry repo skills_str installed_list name agent
    local -a installed_names skill_args agent_args
    for entry in "${skill_entries[@]}"; do
        [[ -n "${entry}" ]] || continue
        repo="${entry%%|*}"
        skills_str="${entry#*|}"

        # 依 source 與（若非萬用字元）name 是否都已安裝，決定要 update 還是 add
        installed_list="$(node -e '
            let input = "";
            process.stdin.on("data", (chunk) => { input += chunk; });
            process.stdin.on("end", () => {
                const repo = process.argv[1];
                const skillsStr = process.argv[2];
                const installed = JSON.parse(input || "[]");
                const fromRepo = installed.filter((s) => s.source === repo);
                if (skillsStr === "*") {
                    if (fromRepo.length > 0) {
                        console.log(fromRepo.map((s) => s.name).join("\n"));
                    }
                    return;
                }
                const wanted = skillsStr.split(" ");
                const fromRepoNames = new Set(fromRepo.map((s) => s.name));
                if (wanted.every((n) => fromRepoNames.has(n))) {
                    console.log(wanted.join("\n"));
                }
            });
        ' "${repo}" "${skills_str}" <<<"${installed_json}")"

        if [[ -n "${installed_list}" ]]; then
            readarray -t installed_names <<<"${installed_list}"
            printf 'updating skills from %s\n' "${repo}"
            npx -y skills update -g -y "${installed_names[@]}" || \
                printf 'warning: failed to update skills from %s\n' "${repo}" >&2
        else
            printf 'adding skills from %s\n' "${repo}"
            skill_args=()
            if [[ "${skills_str}" == "*" ]]; then
                skill_args=(-s '*')
            else
                for name in ${skills_str}; do
                    skill_args+=(-s "${name}")
                done
            fi
            agent_args=()
            for agent in "${target_agents[@]}"; do
                agent_args+=(-a "${agent}")
            done
            npx -y skills add "${repo}" "${skill_args[@]}" "${agent_args[@]}" -g -y || \
                printf 'warning: failed to add skills from %s\n' "${repo}" >&2
        fi
    done

    sync_antigravity_skills
}

## 從指定掛載目錄複製設定；使用者檔案保留既有模式，僅容器系統檔由 root 設定權限。
copy_mounted_file() {
    local base_dir="$1"
    local label="$2"
    local source_name="$3"
    local target="$4"
    local owner="$5"
    local group="$6"
    local mode="$7"
    local source="${base_dir}/${source_name}"

    [[ -f "${source}" ]] || fail "required ${label} configuration '${source}' is not mounted"

    if [[ "${owner}" == "${DEV_USER}" ]]; then
        if [[ -e "${target}" ]]; then
            [[ -f "${target}" ]] && run_as_developer test -w "${target}" \
                || fail "${CONFIG_FILE_ACCESS_ERROR} '${target}'"
            sed 's/\r$//' "${source}" | run_as_developer tee "${target}" >/dev/null
        else
            (umask 077; sed 's/\r$//' "${source}" | run_as_developer tee "${target}" >/dev/null)
        fi
        return 0
    fi

    sed 's/\r$//' "${source}" | run_as_root tee "${target}" >/dev/null
    run_as_root chown "${owner}:${group}" "${target}"
    run_as_root chmod "${mode}" "${target}"
}

copy_config() {
    copy_mounted_file "${CONFIG_DIR}" "Docker" "$@"
}

copy_shared_config() {
    copy_mounted_file "${SHARED_CONFIG_DIR}" "shared" "$@"
}

## 驗證選填 SSH 私鑰檔名，禁止路徑穿越、控制字元與 OpenSSH 保留設定檔名。
validate_ssh_key_name() {
    local key_name="$1"
    if [[ -z "${key_name}" || "${key_name}" == "." || "${key_name}" == ".." \
        || ! "${key_name}" =~ ${SSH_KEY_NAME_PATTERN} ]]; then
        fail "無效的 SSH 私鑰檔名：'${key_name}'"
    fi

    local reserved
    for reserved in "${RESERVED_SSH_FILENAMES[@]}"; do
        if [[ "${key_name}" == "${reserved}" ]]; then
            fail "SSH 私鑰檔名不得使用保留名稱：'${key_name}'"
        fi
    done
}

## 驗證選填 SSH Host 名稱，禁止選項注入或換行。
validate_ssh_host_pattern() {
    local host_name="$1"
    if [[ -z "${host_name}" || "${host_name}" == -* || ! "${host_name}" =~ ${SSH_HOST_PATTERN} ]]; then
        fail "無效的 SSH Host 名稱：'${host_name}'"
    fi
}

## 註冊單一私有 NuGet 套件來源；未設定帳密時以無驗證來源註冊，僅設其一時失敗。
configure_global_nuget_source() {
    local source_name="$1"
    local source_url="$2"

    if dotnet nuget list source 2>/dev/null | grep -Fq -- "${source_name}"; then
        return 0
    fi

    local -a auth_args=()
    if [[ -n "${NUGET_USERNAME:-}" || -n "${NUGET_PASSWORD:-}" ]]; then
        if [[ -z "${NUGET_USERNAME:-}" || -z "${NUGET_PASSWORD:-}" ]]; then
            fail "設定私有 NuGet 驗證時，須同時提供 NUGET_USERNAME 與 NUGET_PASSWORD"
        fi
        auth_args=(
            "--username=${NUGET_USERNAME}"
            "--password=${NUGET_PASSWORD}"
            "--store-password-in-clear-text"
        )
    fi

    dotnet nuget add source "${source_url}" \
        --name "${source_name}" \
        "${auth_args[@]}"
}

## 解析 PRIVATE_NUGET_SOURCES（格式 Name=URL;Name2=URL2），未設定時自動略過。
configure_private_nuget_sources() {
    local raw_sources="${PRIVATE_NUGET_SOURCES:-}"
    [[ -n "${raw_sources//[[:space:]]/}" ]] || return 0

    local -a entries=()
    IFS=';' read -r -a entries <<< "${raw_sources}"

    local entry trimmed name url
    for entry in "${entries[@]}"; do
        trimmed="${entry#"${entry%%[![:space:]]*}"}"
        trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
        [[ -n "${trimmed}" ]] || continue

        if [[ "${trimmed}" != *=* ]]; then
            fail "PRIVATE_NUGET_SOURCES 格式無效（須為 Name=URL，多筆以 ; 分隔）：'${trimmed}'"
        fi
        name="${trimmed%%=*}"
        url="${trimmed#*=}"
        name="${name%"${name##*[![:space:]]}"}"
        url="${url#"${url%%[![:space:]]*}"}"

        if [[ -z "${name}" || -z "${url}" ]]; then
            fail "PRIVATE_NUGET_SOURCES 的名稱與 URL 均不可為空：'${trimmed}'"
        fi
        configure_global_nuget_source "${name}" "${url}"
    done
}

## 依選填環境變數設定個人與工作區 Git 身分；未填寫的項目自動略過。
config_git() {
    local target_home="${1:-${DEV_HOME}}"
    local global_gitconfig="${target_home}/.gitconfig"
    local work_gitconfig="${target_home}/.gitconfig-work"

    git config --file "${global_gitconfig}" worktree.useRelativePaths true
    if ! git config --file "${global_gitconfig}" --get-all safe.directory 2>/dev/null | grep -Fxq '*'; then
        git config --file "${global_gitconfig}" --add safe.directory '*'
    fi

    if [[ -n "${GIT_USER_NAME:-}" ]]; then
        git config --file "${global_gitconfig}" user.name "${GIT_USER_NAME}"
    fi
    if [[ -n "${GIT_USER_EMAIL:-}" ]]; then
        git config --file "${global_gitconfig}" user.email "${GIT_USER_EMAIL}"
    fi

    if [[ -n "${GIT_WORK_DIR:-}" ]]; then
        local work_dir="${GIT_WORK_DIR%/}/"
        local has_work_config=0
        if [[ -n "${GIT_WORK_USER_NAME:-}" ]]; then
            git config --file "${work_gitconfig}" user.name "${GIT_WORK_USER_NAME}"
            has_work_config=1
        fi
        if [[ -n "${GIT_WORK_USER_EMAIL:-}" ]]; then
            git config --file "${work_gitconfig}" user.email "${GIT_WORK_USER_EMAIL}"
            has_work_config=1
        fi
        if [[ -n "${GIT_WORK_SSH_KEY_NAME:-}" ]]; then
            validate_ssh_key_name "${GIT_WORK_SSH_KEY_NAME}"
            git config --file "${work_gitconfig}" core.sshCommand "ssh -F ~/.ssh/config-work"
            has_work_config=1
        fi
        if (( has_work_config )); then
            git config --file "${global_gitconfig}" "includeIf.gitdir:${work_dir}.path" "${work_gitconfig}"
        fi
    fi
}

## 依選填環境變數於執行時 .ssh 動態產生 config 與 config-work；未設定時不覆寫主機原檔。
write_runtime_ssh_configs() {
    local ssh_dir="${1:-${RUNTIME_SSH_DIR}}"
    local owner="${2:-${DEV_USER}}"
    local group="${3:-${DEV_USER}}"

    if [[ -n "${GIT_SSH_KEY_NAME:-}" ]]; then
        validate_ssh_key_name "${GIT_SSH_KEY_NAME}"
        local personal_config="${ssh_dir}/config"
        printf 'Host github.com\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/%s\n  IdentitiesOnly yes\n' \
            "${GIT_SSH_KEY_NAME}" > "${personal_config}"
        chmod 0600 "${personal_config}"
        if [[ "$(stat -c '%U:%G' -- "${personal_config}")" != "${owner}:${group}" ]]; then
            run_as_root chown "${owner}:${group}" -- "${personal_config}"
        fi
    fi

    if [[ -n "${GIT_WORK_SSH_KEY_NAME:-}" ]]; then
        validate_ssh_key_name "${GIT_WORK_SSH_KEY_NAME}"
        local hosts_raw="${GIT_WORK_SSH_HOSTS:-github.com}"
        local normalized_hosts="${hosts_raw//,/ }"
        local -a work_hosts=()
        read -r -a work_hosts <<< "${normalized_hosts}"
        (( ${#work_hosts[@]} > 0 )) || fail "GIT_WORK_SSH_HOSTS 不可為空白"

        local work_config="${ssh_dir}/config-work"
        : > "${work_config}"
        local host_entry
        for host_entry in "${work_hosts[@]}"; do
            validate_ssh_host_pattern "${host_entry}"
            printf 'Host %s\n  HostName %s\n  User git\n  IdentityFile ~/.ssh/%s\n  IdentitiesOnly yes\n\n' \
                "${host_entry}" "${host_entry}" "${GIT_WORK_SSH_KEY_NAME}" >> "${work_config}"
        done
        chmod 0600 "${work_config}"
        if [[ "$(stat -c '%U:%G' -- "${work_config}")" != "${owner}:${group}" ]]; then
            run_as_root chown "${owner}:${group}" -- "${work_config}"
        fi
    fi
}

## 檢查工作區根目錄與各掛載入口，不變更主機權限或遞迴修改資料。
validate_workspace_permissions() {
    local workspace_root="$1"
    validate_config_directory "${workspace_root}"
    local workspace_dir
    for workspace_dir in "${workspace_root}"/*/; do
        if [[ -d "${workspace_dir}" ]]; then
            validate_config_directory "${workspace_dir}"
        fi
    done
}

## 依實際 socket GID 授權容器群組，保留主機 socket 的擁有者與模式。
configure_docker_socket_permissions() {
    local docker_socket="$1"
    if [[ ! -S "${docker_socket}" ]]; then
        printf '未掛載 Docker socket，略過容器內 Docker CLI 授權。\n'
        return 0
    fi
    if run_as_developer test -w "${docker_socket}"; then
        return 0
    fi

    local socket_mode
    socket_mode="$(stat -c '%a' "${docker_socket}")"
    if (( (8#${socket_mode} & SOCKET_GROUP_WRITE_MODE) == 0 )); then
        fail "${SOCKET_ACCESS_ERROR} '${docker_socket}' (mode=${socket_mode})"
    fi

    local socket_gid socket_group group_record
    socket_gid="$(stat -c '%g' "${docker_socket}")"
    if group_record="$(getent group "${socket_gid}")"; then
        socket_group="${group_record%%:*}"
    else
        socket_group="host-docker-${socket_gid}"
        groupadd --gid "${socket_gid}" "${socket_group}"
    fi
    usermod --append --groups "${socket_group}" "${DEV_USER}"
    run_as_developer test -w "${docker_socket}" \
        || fail "${SOCKET_ACCESS_ERROR} '${docker_socket}' (GID=${socket_gid})"
}

## 先完成開發者設定，再由 root 設定 SSH 與長駐服務。
main() {
    getent passwd "${DEV_USER}" >/dev/null || fail "user '${DEV_USER}' does not exist"
    if [[ "$(id -u)" -eq 0 && "${1:-}" != "${SSH_START_ARGUMENT}" ]]; then
        # root 啟動同樣先完成使用者初始化；env PATH 避免 sudo secure_path 隱藏工具鏈。
        exec sudo -n -H --preserve-env="${PRESERVED_ENV}" -u "${DEV_USER}" -- \
            env "PATH=${DEV_PATH}" "${ENTRYPOINT_TARGET}" "$@"
    fi

    if [[ "$(id -u)" -ne 0 ]]; then
        export PATH="${DEV_PATH}"
        validate_workspace_permissions "${WORKSPACE_ROOT}"
        configure_ai_config_dirs
        configure_skills
        configure_acp_tools

        copy_config zshrc "${DEV_HOME}/.zshrc" "${DEV_USER}" "${DEV_USER}" 0644
        copy_config zprofile "${DEV_HOME}/.zprofile" "${DEV_USER}" "${DEV_USER}" 0644
        copy_shared_config global-instructions.md "${DEV_HOME}/.copilot/copilot-instructions.md" "${DEV_USER}" "${DEV_USER}" 0644
        copy_shared_config global-instructions.md "${DEV_HOME}/.claude/CLAUDE.md" "${DEV_USER}" "${DEV_USER}" 0644
        copy_shared_config global-instructions.md "${DEV_HOME}/.codex/AGENTS.md" "${DEV_USER}" "${DEV_USER}" 0644
        copy_shared_config global-instructions.md "${DEV_HOME}/.gemini/GEMINI.md" "${DEV_USER}" "${DEV_USER}" 0644
        copy_config sshd_config /etc/ssh/sshd_config root root 0644

        configure_private_nuget_sources
        config_git
        exec sudo -n --preserve-env="${PRESERVED_ENV}" \
            "${ENTRYPOINT_TARGET}" "${SSH_START_ARGUMENT}" "$@"
    fi

    [[ -d "${HOST_SSH_DIR}" ]] || fail "SSH source directory '${HOST_SSH_DIR}' is not mounted"
    configure_docker_socket_permissions "${DOCKER_SOCKET}"

    install -d -o "${DEV_USER}" -g "${DEV_USER}" -m 0700 "${RUNTIME_SSH_DIR}"
    find "${RUNTIME_SSH_DIR}" -mindepth 1 -maxdepth 1 -type f -delete

    local source_file file_name
    for source_file in "${HOST_SSH_DIR}"/*; do
        [[ -f "${source_file}" ]] || continue
        file_name="${source_file##*/}"
        install -o "${DEV_USER}" -g "${DEV_USER}" -m 0600 \
            -- "${source_file}" "${RUNTIME_SSH_DIR}/${file_name}"
    done

    write_runtime_ssh_configs "${RUNTIME_SSH_DIR}" "${DEV_USER}" "${DEV_USER}"

    shopt -s nullglob
    local -a public_keys=("${HOST_SSH_DIR}"/*.pub)
    shopt -u nullglob
    ((${#public_keys[@]} > 0)) || fail "no '*.pub' files found in '${HOST_SSH_DIR}'"

    install -d -o root -g root -m 0755 "${AUTHORIZED_KEYS_DIR}"
    local temporary_keys
    temporary_keys="$(mktemp)"
    trap 'rm -f "${temporary_keys}"' EXIT

    local public_key
    for public_key in "${public_keys[@]}"; do
        [[ -f "${public_key}" ]] || continue
        ssh-keygen -lf "${public_key}" >/dev/null 2>&1 || \
            fail "invalid public key file '${public_key}'"
        cat "${public_key}" >> "${temporary_keys}"
        printf '\n' >> "${temporary_keys}"
    done

    [[ -s "${temporary_keys}" ]] || fail "the mounted public key files are empty"
    install -o "${DEV_USER}" -g "${DEV_USER}" -m 0600 \
        "${temporary_keys}" "${AUTHORIZED_KEYS_FILE}"
    rm -f "${temporary_keys}"
    trap - EXIT

    ssh-keygen -A >/dev/null
    install -d -m 0755 /run/sshd
    sshd -t -f /etc/ssh/sshd_config

    printf 'SSH server ready for %s; host port is mapped by Docker Compose.\n' "${DEV_USER}"
    exec /usr/sbin/sshd -D -e -f /etc/ssh/sshd_config
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
