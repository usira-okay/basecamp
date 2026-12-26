#!/usr/bin/env bash
# 安裝本機四大 AI CLI（Claude Code、Codex、GitHub Copilot、Antigravity），
# 依 ../shared/ai-skills.json 透過 npx skills 安裝全域 Skills，
# 並將 ../shared/global-instructions.md 同步至各 CLI 全域指令檔。

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "${SCRIPT_DIR}/../common.sh"

export PATH="${HOME}/.local/share/fnm/aliases/default/bin:${HOME}/.local/share/fnm:${HOME}/.cargo/bin:${HOME}/.local/bin:${PATH}"

readonly INSTRUCTION_SOURCE="${LINUX_GUI_REPO_ROOT}/shared/global-instructions.md"
readonly SKILLS_CONFIG_PATH="${LINUX_GUI_REPO_ROOT}/shared/ai-skills.json"
readonly -a SKILL_AGENTS=(claude-code codex github-copilot antigravity)
readonly -a INSTRUCTION_TARGETS=(
    "${HOME}/.copilot/copilot-instructions.md"
    "${HOME}/.claude/CLAUDE.md"
    "${HOME}/.codex/AGENTS.md"
    "${HOME}/.gemini/GEMINI.md"
)

check_prerequisites() {
    [[ -f "${INSTRUCTION_SOURCE}" ]] || fail "找不到全域指令範本檔：${INSTRUCTION_SOURCE}"
    [[ -f "${SKILLS_CONFIG_PATH}" ]] || fail "找不到 AI Skills 清單檔：${SKILLS_CONFIG_PATH}"
    command -v curl >/dev/null 2>&1 || fail "找不到 curl，請先完成 1-system.sh。"
    command -v npx >/dev/null 2>&1 || fail "找不到 npx，請先完成 3-dev.sh 安裝 Node.js LTS。"
    command -v python3 >/dev/null 2>&1 || fail "找不到 python3，請先完成 1-system.sh。"
}

install_cli_if_missing() {
    local display_name="$1"
    local cmd_name="$2"
    local installer_url="$3"

    if command -v "${cmd_name}" >/dev/null 2>&1; then
        info "${display_name} (${cmd_name}) 已安裝，跳過安裝步驟。"
        return 0
    fi

    info "安裝 ${display_name} ..."
    local work_dir
    work_dir="$(mktemp -d "/tmp/basecamp-ai-${cmd_name}.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '${work_dir}'" RETURN

    curl -fsSL "${installer_url}" -o "${work_dir}/install.sh" \
        || fail "${display_name} 安裝腳本下載失敗：${installer_url}"
    bash "${work_dir}/install.sh"

    export PATH="${HOME}/.local/bin:${PATH}"
    command -v "${cmd_name}" >/dev/null 2>&1 \
        || fail "${display_name} 安裝完成後仍找不到執行檔 '${cmd_name}'，請檢查上方輸出。"
}

parse_skills_manifest() {
    python3 -c '
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)

if not isinstance(data, list) or not data:
    raise SystemExit("AI Skills 清單不可為空且必須是 JSON 陣列")

for item in data:
    if not isinstance(item, dict):
        raise SystemExit("AI Skills 項目必須為物件")
    repo = item.get("repo")
    skills = item.get("skills")
    if not isinstance(repo, str) or not repo.strip() or "|" in repo:
        raise SystemExit(f"無效的 repo 欄位: {repo!r}")
    if isinstance(skills, str):
        skills = [skills]
    if not isinstance(skills, list) or not skills:
        raise SystemExit(f"無效的 skills 欄位: {skills!r}")
    cleaned = []
    for s in skills:
        if not isinstance(s, str) or not s.strip() or any(c.isspace() for c in s):
            raise SystemExit(f"無效的 skill 名稱: {s!r}")
        cleaned.append(s)
    joined = " ".join(cleaned)
    print(f"{repo}|{joined}")
' "${SKILLS_CONFIG_PATH}"
}

install_ai_skills() {
    info "依 shared/ai-skills.json 安裝全域 AI Skills..."
    local parsed
    parsed="$(parse_skills_manifest)"

    local -a entries=() agent_args=()
    readarray -t entries <<<"${parsed}"

    local agent
    for agent in "${SKILL_AGENTS[@]}"; do
        agent_args+=(-a "${agent}")
    done

    local entry repo skills_str skill_name
    local -a skill_args=()
    for entry in "${entries[@]}"; do
        [[ -n "${entry}" ]] || continue
        repo="${entry%%|*}"
        skills_str="${entry#*|}"
        skill_args=()
        for skill_name in ${skills_str}; do
            skill_args+=(--skill "${skill_name}")
        done

        info "同步 ${repo} (${skills_str}) ..."
        npx -y skills add "${repo}" "${skill_args[@]}" "${agent_args[@]}" -g -y --copy
    done

    # 確保 Antigravity CLI 獨立 skills 目錄與中央 .agents/skills 保持一致
    local agy_src="${HOME}/.agents/skills"
    local agy_dest="${HOME}/.gemini/antigravity-cli/skills"
    if [[ -d "${agy_src}" ]] && [[ -n "$(ls -A "${agy_src}" 2>/dev/null)" ]]; then
        install -d -m 0755 "${agy_dest}"
        rm -rf "${agy_dest:?}"/* "${agy_dest:?}"/.[!.]* "${agy_dest:?}"/..?* 2>/dev/null || true
        cp -a "${agy_src}"/. "${agy_dest}/"
    fi
}

sync_global_instructions() {
    info "同步 shared/global-instructions.md 至各 AI CLI 全域指令檔..."
    local target parent_dir
    for target in "${INSTRUCTION_TARGETS[@]}"; do
        [[ ! -L "${target}" ]] || fail "全域指令目標檔不得為符號連結：${target}"
        parent_dir="$(dirname -- "${target}")"
        install -d -m 0755 "${parent_dir}"
        sed 's/\r$//' "${INSTRUCTION_SOURCE}" > "${target}"
        chmod 0644 "${target}"
        info "已同步 ${target}"
    done
}

main() {
    require_ubuntu_desktop_user
    check_prerequisites

    install_cli_if_missing "Claude Code" "claude" "https://claude.ai/install.sh"
    install_cli_if_missing "OpenAI Codex" "codex" "https://chatgpt.com/codex/install.sh"
    install_cli_if_missing "GitHub Copilot CLI" "copilot" "https://gh.io/copilot-install"
    install_cli_if_missing "Antigravity CLI" "agy" "https://antigravity.google/cli/install.sh"

    install_ai_skills
    sync_global_instructions

    info "本機 AI 環境設定完成！請重新開啟終端機以載入更新後的工具。"
}

main "$@"
