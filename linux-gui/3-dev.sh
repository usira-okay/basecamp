#!/usr/bin/env bash
# 第 3 階段：安裝本機開發語言工具鏈（fnm/Node LTS、uv/Python、Rustup/copse、lazygit、
# .NET SDK 10 & 11、dotnet-ef）、設定 Git 全域身分、SSH Agent（keychain）與 Zsh／Powerlevel10k 環境。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

readonly FNM_DIR="${HOME}/.local/share/fnm"
readonly CARGO_HOME_DIR="${HOME}/.cargo"
readonly LOCAL_BIN_DIR="${HOME}/.local/bin"
readonly DOTNET_TOOLS_DIR="${HOME}/.dotnet/tools"

# 與 linux-cli 保持相同標記名稱，確保跨腳本相容且重跑不重複追加
readonly AGENT_SSH_DIR="${HOME}/.ssh"
readonly AGENT_HELPER_FILE="${AGENT_SSH_DIR}/basecamp-ssh-agent.sh"
readonly AGENT_BLOCK_BEGIN="# BEGIN basecamp-ssh-agent"
readonly AGENT_BLOCK_END="# END basecamp-ssh-agent"
readonly ZSH_THEME_BEGIN="# BEGIN basecamp-zsh-theme"
readonly ZSH_THEME_END="# END basecamp-zsh-theme"
readonly ZSH_DEV_BEGIN="# BEGIN basecamp-dev-profile"
readonly ZSH_DEV_END="# END basecamp-dev-profile"

readonly OMZ_DIR="${HOME}/.oh-my-zsh"
readonly P10K_DIR="${OMZ_DIR}/custom/themes/powerlevel10k"
readonly ZSH_AUTOSUGGESTIONS_DIR="${OMZ_DIR}/custom/plugins/zsh-autosuggestions"
readonly FZF_DIR="${HOME}/.fzf"

validate_required_git_config() {
    if [[ -z "${GIT_NAME//[[:space:]]/}" || -z "${GIT_EMAIL//[[:space:]]/}" ]]; then
        fail "config.env 的 GIT_NAME 與 GIT_EMAIL 皆不可為空白。"
    fi
}

install_fnm_and_node_lts() {
    info "安裝 fnm 並設定最新 LTS 版 Node.js..."
    install -d -m 0755 "${LOCAL_BIN_DIR}" "${FNM_DIR}"

    if [[ ! -x "${FNM_DIR}/fnm" ]] && ! command -v fnm >/dev/null 2>&1; then
        curl -fsSL https://fnm.vercel.app/install \
            | bash -s -- --install-dir "${FNM_DIR}" --skip-shell
    fi

    export PATH="${FNM_DIR}:${PATH}"
    command -v fnm >/dev/null 2>&1 || fail "fnm 安裝後仍無法執行。"

    fnm install --lts
    fnm default lts-latest

    local default_node="${FNM_DIR}/aliases/default/bin/node"
    [[ -x "${default_node}" ]] || fail "找不到 fnm 預設 Node.js 執行檔：${default_node}"
    export PATH="${FNM_DIR}/aliases/default/bin:${PATH}"
    info "Node.js 已就緒：$(node --version)"
}

install_uv_and_default_python() {
    info "安裝 uv 並設定預設穩定版 Python..."
    if [[ ! -x "${LOCAL_BIN_DIR}/uv" ]] && ! command -v uv >/dev/null 2>&1; then
        curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh
    fi

    export PATH="${LOCAL_BIN_DIR}:${PATH}"
    command -v uv >/dev/null 2>&1 || fail "uv 安裝後仍無法執行。"

    uv python install --default
    info "uv 已就緒：$(uv --version)"
}

install_rust_and_copse() {
    info "安裝 Rustup 工具鏈與 git_worktree_copse (copse)..."
    if [[ ! -x "${CARGO_HOME_DIR}/bin/rustup" ]] && ! command -v rustup >/dev/null 2>&1; then
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
            | sh -s -- -y --no-modify-path --profile default --default-toolchain stable
    fi

    export PATH="${CARGO_HOME_DIR}/bin:${PATH}"
    command -v cargo >/dev/null 2>&1 || fail "Cargo 安裝後仍無法執行。"
    rustup component add rustfmt clippy

    if ! command -v copse >/dev/null 2>&1; then
        cargo install git_worktree_copse --locked
    else
        info "copse 已安裝（$(copse --version)），跳過編譯。"
    fi
}

install_lazygit() {
    if command -v lazygit >/dev/null 2>&1; then
        info "lazygit 已安裝，跳過。"
        return 0
    fi

    info "從 GitHub Releases 安裝 lazygit（終端機 Git TUI）..."
    local api_url="https://api.github.com/repos/jesseduffield/lazygit/releases/latest"
    local release_json download_url
    release_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "${api_url}")" \
        || fail "無法讀取 lazygit GitHub Releases API：${api_url}"

    download_url="$(python3 -c '
import json
import re
import sys

data = json.load(sys.stdin)
for asset in data.get("assets") or []:
    name = asset.get("name") or ""
    url = asset.get("browser_download_url") or ""
    if re.search(r"linux_(x86_64|amd64)\.tar\.gz$", name, re.IGNORECASE) and url:
        print(url)
        sys.exit(0)
sys.exit(1)
' <<<"${release_json}")" || fail "找不到適用於 Linux x86_64 的 lazygit 發行套件。"

    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-lazygit.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    curl -fL --retry 3 -o "${work_dir}/lazygit.tar.gz" "${download_url}" || fail "lazygit 下載失敗。"
    tar -xzf "${work_dir}/lazygit.tar.gz" -C "${work_dir}" lazygit
    install -d -m 0755 "${LOCAL_BIN_DIR}"
    install -m 0755 "${work_dir}/lazygit" "${LOCAL_BIN_DIR}/lazygit"
}

install_dotnet_sdks_and_tools() {
    info "安裝 .NET SDK 10 與 .NET SDK 11（Ubuntu 官方套件庫與 ppa:dotnet/backports）..."
    if ! grep -Rqs "dotnet/backports" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
        sudo add-apt-repository -y ppa:dotnet/backports
    fi
    sudo apt-get update
    sudo apt-get install -y --no-remove dotnet-sdk-10.0 dotnet-sdk-11.0

    export PATH="${DOTNET_TOOLS_DIR}:${PATH}"
    configure_nuget_sources
    dotnet tool update --global dotnet-ef
}

configure_nuget_sources() {
    local official_url="https://api.nuget.org/v3/index.json"
    if ! dotnet nuget list source 2>/dev/null | grep -Fq -- "${official_url}"; then
        dotnet nuget add source "${official_url}" --name "nuget.org"
    fi

    local raw_sources="${PRIVATE_NUGET_SOURCES:-}"
    [[ -n "${raw_sources//[[:space:]]/}" ]] || return 0

    local -a auth_args=()
    if [[ -n "${NUGET_USERNAME:-}" || -n "${NUGET_PASSWORD:-}" ]]; then
        if [[ -z "${NUGET_USERNAME:-}" || -z "${NUGET_PASSWORD:-}" ]]; then
            fail "設定私有 NuGet 驗證時，config.env 必須同時提供 NUGET_USERNAME 與 NUGET_PASSWORD。"
        fi
        auth_args=(
            "--username=${NUGET_USERNAME}"
            "--password=${NUGET_PASSWORD}"
            "--store-password-in-clear-text"
        )
    fi

    local -a entries=()
    IFS=';' read -r -a entries <<< "${raw_sources}"
    local entry trimmed name url
    for entry in "${entries[@]}"; do
        trimmed="${entry#"${entry%%[![:space:]]*}"}"
        trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
        [[ -n "${trimmed}" ]] || continue
        [[ "${trimmed}" == *=* ]] || fail "PRIVATE_NUGET_SOURCES 格式無效（須為 Name=URL）：'${trimmed}'"
        name="${trimmed%%=*}"
        url="${trimmed#*=}"
        name="${name%"${name##*[![:space:]]}"}"
        url="${url#"${url%%[![:space:]]*}"}"
        [[ -n "${name}" && -n "${url}" ]] || fail "PRIVATE_NUGET_SOURCES 的名稱與 URL 均不可為空：'${trimmed}'"

        if ! dotnet nuget list source 2>/dev/null | grep -Fq -- "${name}"; then
            dotnet nuget add source "${url}" --name "${name}" "${auth_args[@]}"
        fi
    done
}

configure_git_environment() {
    info "設定 Git 全域身分與偏好選項..."
    command -v npx >/dev/null 2>&1 || fail "找不到 npx，請確認 fnm 與 Node.js LTS 已安裝。"

    npx -y @willh/git-setup --name "${GIT_NAME}" --email "${GIT_EMAIL}"
    if ! git config --global --get-all safe.directory 2>/dev/null | grep -Fxq '*'; then
        git config --global --add safe.directory '*'
    fi
    git config --global worktree.useRelativePaths true
    git config --global fetch.prune true

    local global_gitignore="${HOME}/.gitignore_global"
    if [[ ! -f "${global_gitignore}" ]] || ! grep -Fxq '*.lscache' "${global_gitignore}"; then
        printf '\n*.lscache\n' >> "${global_gitignore}"
    fi
    git config --global core.excludesfile "${global_gitignore}"
}

clone_if_missing() {
    local repo_url="$1"
    local target_dir="$2"
    [[ ! -L "${target_dir}" ]] || fail "目標路徑不得為符號連結：${target_dir}"
    [[ ! -e "${target_dir}" ]] || return 0

    local parent_dir staging_dir
    parent_dir="$(dirname -- "${target_dir}")"
    install -d -m 0755 "${parent_dir}"
    staging_dir="$(mktemp -d "${parent_dir}/.clone.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${staging_dir}'" RETURN

    git clone --depth=1 -- "${repo_url}" "${staging_dir}/repo"
    mv -T -- "${staging_dir}/repo" "${target_dir}"
}

configure_ssh_agent_hook() {
    info "設定 keychain SSH agent 登入整合..."
    [[ ! -L "${AGENT_SSH_DIR}" ]] || fail "~/.ssh 不得為符號連結。"
    install -d -m 0700 "${AGENT_SSH_DIR}"

    local helper_body shell_body ssh_config_body
    helper_body="$(cat <<'EOF'
case $- in
    *i*) ;;
    *) return 0 ;;
esac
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
EOF
)"
    shell_body="$(cat <<'EOF'
case $- in
    *i*) . "$HOME/.ssh/basecamp-ssh-agent.sh" ;;
esac
EOF
)"
    ssh_config_body="$(cat <<'EOF'
Host *
    AddKeysToAgent yes
EOF
)"

    write_user_managed_block "${AGENT_HELPER_FILE}" "${helper_body}" "${AGENT_BLOCK_BEGIN}" "${AGENT_BLOCK_END}" "0600"
    write_user_managed_block "${HOME}/.bashrc" "${shell_body}" "${AGENT_BLOCK_BEGIN}" "${AGENT_BLOCK_END}" "0644"
    write_user_managed_block "${HOME}/.zshrc" "${shell_body}" "${AGENT_BLOCK_BEGIN}" "${AGENT_BLOCK_END}" "0644"
    write_user_managed_block "${AGENT_SSH_DIR}/config" "${ssh_config_body}" "${AGENT_BLOCK_BEGIN}" "${AGENT_BLOCK_END}" "0600"
}

configure_zsh_and_desktop_path() {
    info "設定 Zsh、Oh My Zsh、Powerlevel10k、fzf 與桌面階段 PATH..."
    clone_if_missing "https://github.com/ohmyzsh/ohmyzsh.git" "${OMZ_DIR}"
    clone_if_missing "https://github.com/romkatv/powerlevel10k.git" "${P10K_DIR}"
    clone_if_missing "https://github.com/zsh-users/zsh-autosuggestions.git" "${ZSH_AUTOSUGGESTIONS_DIR}"
    clone_if_missing "https://github.com/junegunn/fzf.git" "${FZF_DIR}"
    "${FZF_DIR}/install" --key-bindings --completion --no-update-rc

    local zsh_theme_body zsh_dev_body path_block
    zsh_theme_body="$(cat <<'EOF'
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"
export FZF_BASE="$HOME/.fzf"
plugins=(git history-substring-search fzf zsh-autosuggestions)
source "$ZSH/oh-my-zsh.sh"
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
EOF
)"
    zsh_dev_body="$(cat <<'EOF'
typeset -U path PATH
export PATH="$HOME/.local/share/fnm/aliases/default/bin:$HOME/.local/share/fnm:$HOME/.dotnet/tools:$HOME/.cargo/bin:$HOME/.local/bin:$PATH"

if command -v fnm >/dev/null 2>&1; then
    eval "$(fnm env --use-on-cd --shell zsh)"
fi

[[ ! -f ~/.fzf.zsh ]] || source ~/.fzf.zsh

de() {
    docker exec -it "$1" "${2:-zsh}"
}

d() {
    local desktop_dir="${HOME}/Desktop"
    if command -v xdg-user-dir >/dev/null 2>&1; then
        desktop_dir="$(xdg-user-dir DESKTOP)"
    fi
    cd -- "${desktop_dir}" || return
}

Invoke_Copse() {
    local output status=0
    output="$(copse "$@")" || status=$?
    printf '%s\n' "${output}"
    local cd_line
    cd_line="$(printf '%s\n' "${output}" | grep '^COPSE_CD:' | tail -n 1 || true)"
    if [[ -n "${cd_line}" ]]; then
        cd -- "${cd_line#COPSE_CD:}" || return
    fi
    return "${status}"
}
alias wt='Invoke_Copse'

c() {
    copilot --yolo "$@"
}

a() {
    agy --dangerously-skip-permissions "$@"
}

cc() {
    claude --allow-dangerously-skip-permissions --dangerously-skip-permissions "$@"
}

co() {
    codex --dangerously-bypass-approvals-and-sandbox --dangerously-bypass-hook-trust "$@"
}
EOF
)"
    path_block="$(cat <<'EOF'
export PATH="$HOME/.local/share/fnm/aliases/default/bin:$HOME/.local/share/fnm:$HOME/.dotnet/tools:$HOME/.cargo/bin:$HOME/.local/bin:$PATH"
EOF
)"

    write_user_managed_block "${HOME}/.zshrc" "${zsh_theme_body}" "${ZSH_THEME_BEGIN}" "${ZSH_THEME_END}" "0644"
    write_user_managed_block "${HOME}/.zshrc" "${zsh_dev_body}" "${ZSH_DEV_BEGIN}" "${ZSH_DEV_END}" "0644"
    write_user_managed_block "${HOME}/.zprofile" "${path_block}" "${ZSH_DEV_BEGIN}" "${ZSH_DEV_END}" "0644"
    write_user_managed_block "${HOME}/.profile" "${path_block}" "${ZSH_DEV_BEGIN}" "${ZSH_DEV_END}" "0644"

    # 讓 GNOME Wayland 桌面環境直接啟動的 GUI 程式（如 VS Code）也能取得使用者工具鏈 PATH
    install -d -m 0755 "${HOME}/.config/environment.d"
    cat > "${HOME}/.config/environment.d/90-basecamp-path.conf" <<'EOF'
PATH=$HOME/.local/share/fnm/aliases/default/bin:$HOME/.local/share/fnm:$HOME/.dotnet/tools:$HOME/.cargo/bin:$HOME/.local/bin:$PATH
EOF

    local current_user zsh_path
    current_user="$(id -un)"
    zsh_path="$(command -v zsh)"
    if [[ "$(getent passwd "${current_user}" | cut -d: -f7)" != "${zsh_path}" ]]; then
        sudo chsh -s "${zsh_path}" "${current_user}"
    fi
}

main() {
    require_ubuntu_desktop_user
    load_gui_config --required
    validate_required_git_config

    install_fnm_and_node_lts
    install_uv_and_default_python
    install_rust_and_copse
    install_lazygit
    install_dotnet_sdks_and_tools
    configure_git_environment
    configure_ssh_agent_hook
    configure_zsh_and_desktop_path

    info "第 3 階段開發環境與個人 Profile 設定完成！重新開啟終端機（或重新登入桌面）後即可載入 Zsh 與 Powerlevel10k。"
}

main "$@"
