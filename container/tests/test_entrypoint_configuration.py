"""驗證容器入口腳本的共用清單讀取與選填環境變數動態設定邏輯。"""

import getpass
import grp
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest


CONTAINER_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = CONTAINER_ROOT.parent
ENTRYPOINT = CONTAINER_ROOT / "docker" / "entrypoint.sh"
SHARED_DIR = REPO_ROOT / "shared"


class EntrypointConfigurationTests(unittest.TestCase):
    """以隔離暫存目錄驗證 shared 清單、Git、SSH 與私有 NuGet 動態設定。"""

    def setUp(self):
        self.temp_dir = Path(tempfile.mkdtemp(prefix="basecamp-entrypoint-test-"))
        self.addCleanup(
            subprocess.run,
            ["rm", "-rf", "--", str(self.temp_dir)],
            check=True,
        )
        self.current_user = getpass.getuser()
        self.current_group = grp.getgrgid(os.getgid()).gr_name

    def _run_bash(self, script, extra_env=None):
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "HOME": str(self.temp_dir),
            "DEV_USER": self.current_user,
            "SHARED_CONFIG_DIR": str(SHARED_DIR),
        }
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", "-c", 'source "$1"\n' + script, "entrypoint-test", str(ENTRYPOINT)],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_loads_actual_shared_ai_skills_manifest(self):
        """實際讀取 shared/ai-skills.json 並輸出預期 repo|skills 格式。"""
        result = self._run_bash('load_shared_skill_entries "$SHARED_CONFIG_DIR/ai-skills.json"')
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.strip().splitlines()
        self.assertIn("github/awesome-copilot|copilot-sdk", lines)
        self.assertIn("DietrichGebert/ponytail|*", lines)
        self.assertIn("usira-okay/skills|copse", lines)

    def test_rejects_missing_or_invalid_skills_manifest(self):
        """缺少或損壞的 skills 清單必須失敗中止。"""
        missing = self.temp_dir / "missing.json"
        result_missing = self._run_bash(f'load_shared_skill_entries "{missing}"')
        self.assertNotEqual(result_missing.returncode, 0)

        invalid = self.temp_dir / "invalid.json"
        invalid.write_text('[{"repo": "", "skills": []}]', encoding="utf-8")
        result_invalid = self._run_bash(f'load_shared_skill_entries "{invalid}"')
        self.assertNotEqual(result_invalid.returncode, 0)

    def test_copy_shared_config_strips_crlf(self):
        """共用指令檔複製時應移除 CRLF 並保留文字內容。"""
        fake_shared = self.temp_dir / "shared"
        fake_shared.mkdir()
        (fake_shared / "global-instructions.md").write_bytes(b"# Title\r\nLine 2\r\n")
        target = self.temp_dir / "CLAUDE.md"

        result = self._run_bash(
            f'copy_shared_config global-instructions.md "{target}" '
            f'"{self.current_user}" "{self.current_group}" 0644',
            extra_env={"SHARED_CONFIG_DIR": str(fake_shared)},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(target.read_bytes(), b"# Title\nLine 2\n")

    def test_config_git_skips_optional_identity_when_unset(self):
        """未提供選填 Git 變數時，僅寫入通用安全設定且重複執行不累積。"""
        home = self.temp_dir / "home-empty"
        home.mkdir()
        for _ in range(2):
            result = self._run_bash(f'config_git "{home}"')
            self.assertEqual(result.returncode, 0, result.stderr)

        gitconfig = (home / ".gitconfig").read_text(encoding="utf-8")
        self.assertIn("useRelativePaths = true", gitconfig)
        self.assertEqual(gitconfig.count("directory = *"), 1)
        self.assertNotIn("email =", gitconfig)
        self.assertFalse((home / ".gitconfig-work").exists())

    def test_config_git_writes_personal_and_work_profiles(self):
        """提供個人與工作區 Git 變數時，應建立對應設定檔與 includeIf 規則。"""
        home = self.temp_dir / "home-configured"
        home.mkdir()
        result = self._run_bash(
            f'config_git "{home}"',
            extra_env={
                "GIT_USER_NAME": "Alice",
                "GIT_USER_EMAIL": "alice@example.com",
                "GIT_WORK_DIR": "/workspace/Work",
                "GIT_WORK_USER_NAME": "Alice Work",
                "GIT_WORK_USER_EMAIL": "alice@corp.example.com",
                "GIT_WORK_SSH_KEY_NAME": "work_ed25519",
            },
        )
        self.assertEqual(result.returncode, 0, result.stderr)

        global_cfg = (home / ".gitconfig").read_text(encoding="utf-8")
        work_cfg = (home / ".gitconfig-work").read_text(encoding="utf-8")
        self.assertIn("alice@example.com", global_cfg)
        self.assertIn('gitdir:/workspace/Work/', global_cfg)
        self.assertIn("alice@corp.example.com", work_cfg)
        self.assertIn("ssh -F ~/.ssh/config-work", work_cfg)

    def test_write_runtime_ssh_configs_generates_and_validates(self):
        """動態產生 0600 權限的 SSH config / config-work，並拒絕非法名稱。"""
        ssh_dir = self.temp_dir / "ssh"
        ssh_dir.mkdir(mode=0o700)

        # 未設定變數時不產生任何檔案
        empty_res = self._run_bash(
            f'write_runtime_ssh_configs "{ssh_dir}" "{self.current_user}" "{self.current_group}"'
        )
        self.assertEqual(empty_res.returncode, 0, empty_res.stderr)
        self.assertEqual(list(ssh_dir.iterdir()), [])

        # 設定個人與多筆工作區 Host（逗號與空白混合）
        ok_res = self._run_bash(
            f'write_runtime_ssh_configs "{ssh_dir}" "{self.current_user}" "{self.current_group}"',
            extra_env={
                "GIT_SSH_KEY_NAME": "personal_ed25519",
                "GIT_WORK_SSH_KEY_NAME": "work_ed25519",
                "GIT_WORK_SSH_HOSTS": "github.com, gitlab.example.com bitbucket.org",
            },
        )
        self.assertEqual(ok_res.returncode, 0, ok_res.stderr)

        personal_cfg = ssh_dir / "config"
        work_cfg = ssh_dir / "config-work"
        self.assertEqual(stat.S_IMODE(personal_cfg.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(work_cfg.stat().st_mode), 0o600)
        self.assertIn("IdentityFile ~/.ssh/personal_ed25519", personal_cfg.read_text(encoding="utf-8"))
        work_text = work_cfg.read_text(encoding="utf-8")
        for host in ("github.com", "gitlab.example.com", "bitbucket.org"):
            self.assertIn(f"Host {host}", work_text)
        self.assertIn("IdentityFile ~/.ssh/work_ed25519", work_text)

        # 拒絕路徑穿越、保留檔名與選項注入 Host
        for bad_env in (
            {"GIT_SSH_KEY_NAME": "../secret"},
            {"GIT_SSH_KEY_NAME": "authorized_keys"},
            {"GIT_WORK_SSH_KEY_NAME": "work_key", "GIT_WORK_SSH_HOSTS": "-oProxyCommand=evil"},
        ):
            bad_res = self._run_bash(
                f'write_runtime_ssh_configs "{ssh_dir}" "{self.current_user}" "{self.current_group}"',
                extra_env=bad_env,
            )
            self.assertNotEqual(bad_res.returncode, 0)

    def test_configure_private_nuget_sources(self):
        """驗證私有 NuGet 來源解析、已存在跳過與驗證參數檢查。"""
        log_file = self.temp_dir / "dotnet.log"
        mock_dotnet = f"""
dotnet() {{
    if [[ "$1 $2" == "nuget list" ]]; then
        printf 'Registered Sources:\\n  1.  Existing.Feed [Enabled]\\n'
        return 0
    fi
    printf '%s\\n' "$*" >> "{log_file}"
}}
"""
        # 未設定時不呼叫 dotnet
        empty_res = self._run_bash(mock_dotnet + "\nconfigure_private_nuget_sources")
        self.assertEqual(empty_res.returncode, 0, empty_res.stderr)
        self.assertFalse(log_file.exists())

        # 多筆設定（含已存在跳過與 URL query string 中的 =）
        ok_res = self._run_bash(
            mock_dotnet + "\nconfigure_private_nuget_sources",
            extra_env={
                "PRIVATE_NUGET_SOURCES": (
                    "Existing.Feed=https://nuget.example.com/v3/index.json; "
                    "Corp.Release=https://nuget.example.com/feed/index.json?api-version=3;"
                ),
                "NUGET_USERNAME": "ci-user",
                "NUGET_PASSWORD": "secret",
            },
        )
        self.assertEqual(ok_res.returncode, 0, ok_res.stderr)
        logged = log_file.read_text(encoding="utf-8")
        self.assertNotIn("Existing.Feed", logged)
        self.assertIn(
            "nuget add source https://nuget.example.com/feed/index.json?api-version=3 "
            "--name Corp.Release --username=ci-user --password=secret --store-password-in-clear-text",
            logged,
        )

        # 僅提供帳號未提供密碼，或缺少 = 號時必須失敗
        partial_auth = self._run_bash(
            mock_dotnet + "\nconfigure_private_nuget_sources",
            extra_env={
                "PRIVATE_NUGET_SOURCES": "Corp.Dev=https://nuget.example.com/v3/index.json",
                "NUGET_USERNAME": "ci-user",
            },
        )
        self.assertNotEqual(partial_auth.returncode, 0)

        malformed = self._run_bash(
            mock_dotnet + "\nconfigure_private_nuget_sources",
            extra_env={"PRIVATE_NUGET_SOURCES": "https://nuget.example.com/v3/index.json"},
        )
        self.assertNotEqual(malformed.returncode, 0)

    def test_configure_acp_tools_maintains_nvm_default_packages_and_installs_missing(self):
        """驗證 NVM default-packages 冪等寫入與各已安裝 Node 版本的缺漏 ACP 工具補裝。"""
        nvm_dir = self.temp_dir / "nvm"
        nvm_dir.mkdir()
        log_file = self.temp_dir / "nvm-npm.log"

        (nvm_dir / "nvm.sh").write_text(
            f'nvm() {{ printf "nvm %s\\n" "$*" >> "{log_file}"; }}\n',
            encoding="utf-8",
        )

        # v26.0.0：兩個 ACP 工具皆已存在且可執行
        v26_bin = nvm_dir / "versions" / "node" / "v26.0.0" / "bin"
        v26_bin.mkdir(parents=True)
        for tool in ("codex-acp", "claude-agent-acp"):
            tool_path = v26_bin / tool
            tool_path.write_text("#!/bin/sh\n", encoding="utf-8")
            tool_path.chmod(0o755)

        # v24.0.0：僅安裝了 codex-acp，缺少 claude-agent-acp
        v24_bin = nvm_dir / "versions" / "node" / "v24.0.0" / "bin"
        v24_bin.mkdir(parents=True)
        v24_codex = v24_bin / "codex-acp"
        v24_codex.write_text("#!/bin/sh\n", encoding="utf-8")
        v24_codex.chmod(0o755)

        mock_npm = f'npm() {{ printf "npm %s\\n" "$*" >> "{log_file}"; }}'
        for _ in range(2):
            res = self._run_bash(f'{mock_npm}\nconfigure_acp_tools "{nvm_dir}"')
            self.assertEqual(res.returncode, 0, res.stderr)

        default_pkgs = (nvm_dir / "default-packages").read_text(encoding="utf-8").splitlines()
        self.assertEqual(
            default_pkgs,
            ["@agentclientprotocol/codex-acp", "@agentclientprotocol/claude-agent-acp"],
        )

        logged_lines = log_file.read_text(encoding="utf-8").splitlines()
        self.assertEqual(
            logged_lines,
            [
                "nvm use --silent v24.0.0",
                "npm install -g @agentclientprotocol/claude-agent-acp",
                "nvm use --silent v24.0.0",
                "npm install -g @agentclientprotocol/claude-agent-acp",
            ],
        )


if __name__ == "__main__":
    unittest.main()
