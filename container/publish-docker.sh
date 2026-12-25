#!/usr/bin/env bash

# 使用共用 Dockerfile 建置並發布開發映像到 Docker Hub，參數與 publish-docker.ps1 對應。
# 用法：bash publish-docker.sh [--username 名稱] [--repository 名稱] [--tag 版本]
#                              [--skip-login] [--also-tag-latest] [--env-file 路徑]
#                              [--show-latest]
# 設定優先順序：命令列參數 > 環境變數 > 設定檔；省略 --env-file 時使用 linux/.env，
# 不存在才相容讀取根目錄 .env。
# --show-latest 只查詢 Docker Hub 最近推送的版本 tag（排除 latest）後結束，不登入、不建置、不推送；
# 僅需 DOCKERHUB_USERNAME 與 DOCKERHUB_REPOSITORY，且 repository 須為公開。
#
# 呼叫範例（請在 container 目錄執行；設定檔需含 DOCKERHUB_USERNAME、DOCKERHUB_REPOSITORY、DOCKERHUB_TOKEN）：
#   bash publish-docker.sh                                    # 以設定檔的 DOCKERHUB_TAG（預設 latest）發布
#   bash publish-docker.sh --tag 1.0.0                        # 發布 1.0.0，不更新 latest
#   bash publish-docker.sh --tag 1.0.0 --also-tag-latest      # 發布 1.0.0 並同步更新 latest
#   bash publish-docker.sh --env-file ./windows/.env          # 改用指定的設定檔
#   bash publish-docker.sh --skip-login --tag 1.0.0           # 已執行過 docker login 時略過登入
#   DOCKERHUB_TOKEN=xxx bash publish-docker.sh --tag 1.0.0    # 以環境變數提供 token
#   bash publish-docker.sh --show-latest                      # 只查詢 Docker Hub 最新版本，不發布

set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT
readonly DEFAULT_ENV_FILE="${PROJECT_ROOT}/linux/.env"
readonly LEGACY_ENV_FILE="${PROJECT_ROOT}/.env"
readonly PLATFORM='linux/amd64'
readonly LATEST_TAG='latest'
readonly REPOSITORY_PATTERN='^[a-z0-9]+([._-][a-z0-9]+)*$'
readonly TAG_PATTERN='^[a-zA-Z0-9][a-zA-Z0-9._-]*$'
readonly DOUBLE_QUOTED_PATTERN='^"(.*)"$'
readonly SINGLE_QUOTED_PATTERN="^'(.*)'\$"
readonly HUB_API_URL='https://hub.docker.com/v2/repositories'
# ordering=last_updated 實測為由新到舊；排除 latest 後只需前 2 筆。
readonly HUB_TAGS_QUERY='tags?page_size=2&ordering=last_updated'
readonly TAG_NAME_FIELD_PATTERN='"name":"[^"]*"'

readonly MSG_ERROR_PREFIX='錯誤：'
readonly MSG_USAGE='用法：publish-docker.sh [--username 名稱] [--repository 名稱] [--tag 版本] [--skip-login] [--also-tag-latest] [--env-file 路徑] [--show-latest]'
readonly MSG_MISSING_VALUE='參數需要指定值：'
readonly MSG_UNKNOWN_OPTION='未知的參數：'
readonly MSG_NO_DOCKER='找不到 docker CLI，請先安裝 Docker Desktop 或 Docker Engine。'
readonly MSG_NO_USERNAME='請設定 DOCKERHUB_USERNAME，或使用 --username。'
readonly MSG_NO_REPOSITORY='請設定 DOCKERHUB_REPOSITORY，或使用 --repository。'
readonly MSG_BAD_REPOSITORY='Repository 名稱格式無效：'
readonly MSG_BAD_TAG='Tag 格式無效：'
readonly MSG_NO_TOKEN='請設定 DOCKERHUB_TOKEN（或既有的 DOCKER_ACCESS_TOKEN），或使用 --skip-login。'
readonly MSG_LOGIN_FAILED='Docker Hub 登入失敗。'
readonly MSG_PUBLISHED='已發布'
readonly MSG_NO_CURL='找不到 curl，無法查詢 Docker Hub。'
readonly MSG_QUERY_FAILED='查詢 Docker Hub 失敗，請確認 repository 存在且為公開：'
readonly MSG_LATEST_VERSION='Docker Hub 最新版本：'
readonly MSG_NO_VERSION_TAG='Docker Hub 上尚無 latest 以外的版本 tag：'

username=''
repository=''
tag=''
skip_login=0
also_tag_latest=0
show_latest=0
env_file=''

# 顯示錯誤訊息並結束；訊息集中於上方常數。
fail() {
    printf '%s%s%s\n' "${MSG_ERROR_PREFIX}" "$1" "${2:-}" >&2
    exit 1
}

# 解析命令列參數，選項值缺漏或未知選項時直接失敗。
parse_args() {
    while (( $# > 0 )); do
        case "$1" in
            --skip-login) skip_login=1 ;;
            --also-tag-latest) also_tag_latest=1 ;;
            --show-latest) show_latest=1 ;;
            --username | --repository | --tag | --env-file)
                (( $# >= 2 )) || fail "${MSG_MISSING_VALUE}" "$1"
                case "$1" in
                    --username) username="$2" ;;
                    --repository) repository="$2" ;;
                    --tag) tag="$2" ;;
                    --env-file) env_file="$2" ;;
                esac
                shift
                ;;
            *)
                printf '%s\n' "${MSG_USAGE}" >&2
                fail "${MSG_UNKNOWN_OPTION}" "$1"
                ;;
        esac
        shift
    done
}

# 以文字解析讀取設定檔的值（不 source，避免執行檔案內容）；容忍 CRLF 與成對引號。
get_dotenv_value() {
    local path="$1" name="$2" value
    [[ -f "${path}" ]] || return 0
    value="$(sed -n -E "/^[[:space:]]*${name}[[:space:]]*=/{s/^[[:space:]]*${name}[[:space:]]*=[[:space:]]*//;s/[[:space:]]+\$//;p;q;}" "${path}")"
    if [[ "${value}" =~ ${DOUBLE_QUOTED_PATTERN} || "${value}" =~ ${SINGLE_QUOTED_PATTERN} ]]; then
        value="${BASH_REMATCH[1]}"
    fi
    printf '%s' "${value}"
}

# 依序取環境變數、設定檔；主名稱皆空時再以相容名稱重試。
get_setting() {
    local name="$1" fallback="${2:-}" value
    value="${!name:-}"
    [[ -n "${value}" ]] || value="$(get_dotenv_value "${env_file}" "${name}")"
    if [[ -z "${value}" && -n "${fallback}" ]]; then
        value="${!fallback:-}"
        [[ -n "${value}" ]] || value="$(get_dotenv_value "${env_file}" "${fallback}")"
    fi
    printf '%s' "${value}"
}

# 顯示 Docker Hub 最近推送的版本 tag（排除 latest）；僅支援公開 repository，不需要 docker CLI。
# shortcut: 以 grep 擷取 JSON 的 name 欄位以免依賴 jq，API 回應結構改變或需要私有 repository 時改用 jq 與登入 token。
show_latest_version() {
    local response name latest=''
    command -v curl > /dev/null || fail "${MSG_NO_CURL}"
    response="$(curl -fsS "${HUB_API_URL}/${username}/${repository}/${HUB_TAGS_QUERY}")" ||
        fail "${MSG_QUERY_FAILED}" "${username}/${repository}"
    while IFS= read -r name; do
        if [[ "${name}" != "${LATEST_TAG}" ]]; then
            latest="${name}"
            break
        fi
    done < <(grep -o "${TAG_NAME_FIELD_PATTERN}" <<< "${response}" | sed -E 's/^"name":"(.*)"$/\1/')
    if [[ -n "${latest}" ]]; then
        printf '%s%s/%s:%s\n' "${MSG_LATEST_VERSION}" "${username}" "${repository}" "${latest}"
    else
        printf '%s%s/%s\n' "${MSG_NO_VERSION_TAG}" "${username}" "${repository}"
    fi
}

parse_args "$@"

if [[ -z "${env_file}" ]]; then
    env_file="${DEFAULT_ENV_FILE}"
    [[ -f "${env_file}" ]] || env_file="${LEGACY_ENV_FILE}"
fi

[[ -n "${username}" ]] || username="$(get_setting DOCKERHUB_USERNAME)"
[[ -n "${repository}" ]] || repository="$(get_setting DOCKERHUB_REPOSITORY)"
[[ -n "${tag}" ]] || tag="$(get_setting DOCKERHUB_TAG)"
[[ -n "${tag}" ]] || tag="${LATEST_TAG}"

[[ -n "${username}" ]] || fail "${MSG_NO_USERNAME}"
[[ -n "${repository}" ]] || fail "${MSG_NO_REPOSITORY}"
[[ "${repository}" =~ ${REPOSITORY_PATTERN} ]] || fail "${MSG_BAD_REPOSITORY}" "${repository}"

if (( show_latest )); then
    show_latest_version
    exit 0
fi

[[ "${tag}" =~ ${TAG_PATTERN} ]] || fail "${MSG_BAD_TAG}" "${tag}"
command -v docker > /dev/null || fail "${MSG_NO_DOCKER}"

image="${username}/${repository}:${tag}"
latest_image="${username}/${repository}:${LATEST_TAG}"

if (( ! skip_login )); then
    token="$(get_setting DOCKERHUB_TOKEN DOCKER_ACCESS_TOKEN)"
    [[ -n "${token}" ]] || fail "${MSG_NO_TOKEN}"
    # token 只經 stdin 傳入，不出現在命令列參數。
    printf '%s' "${token}" | docker login --username "${username}" --password-stdin || fail "${MSG_LOGIN_FAILED}"
fi

docker build --platform "${PLATFORM}" --tag "${image}" "${PROJECT_ROOT}"
docker push "${image}"

if (( also_tag_latest )) && [[ "${tag}" != "${LATEST_TAG}" ]]; then
    docker tag "${image}" "${latest_image}"
    docker push "${latest_image}"
    printf '%s %s %s\n' "${MSG_PUBLISHED}" "${image}" "${latest_image}"
else
    printf '%s %s\n' "${MSG_PUBLISHED}" "${image}"
fi
