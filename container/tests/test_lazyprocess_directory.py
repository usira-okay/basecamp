"""驗證容器啟動時只修正 LazyProcess 設定根目錄的權限。"""

import os
from pathlib import Path
import pwd
import stat
import subprocess
import tempfile
import unittest


ENTRYPOINT = Path(__file__).resolve().parents[1] / "docker" / "entrypoint.sh"
DEV_USER = "developer"
PRIVATE_MODE = 0o700
SHARED_MODE = 0o777
PARENT_MODE = 0o755
FILE_MODE = 0o644
ROOT_FAILURE_STATUS = 73
ROOT_FAILURE_MESSAGE = "模擬 root 安裝失敗"
FILE_CONTENT = "保留既有 LazyProcess 資料\n"


class LazyprocessDirectoryTests(unittest.TestCase):
    """以隔離暫存目錄驗證擁有者、模式與失敗處理。"""

    def setUp(self):
        """建立獨立暫存目錄，所有權限操作均限制於此目錄。"""
        self.workspace = Path(tempfile.mkdtemp(prefix="lazyprocess-permissions-"))
        self.addCleanup(
            subprocess.run,
            ["sudo", "-n", "rm", "-rf", "--", str(self.workspace)],
            check=True,
        )
        self.workspace.chmod(PARENT_MODE)
        self.developer = pwd.getpwnam(DEV_USER)

    def _root_directory(self, name, mode=SHARED_MODE):
        directory = self.workspace / name
        subprocess.run(
            [
                "sudo", "-n", "install", "-d", "-o", "root", "-g", "root",
                "-m", format(mode, "o"), "--", str(directory),
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        return directory

    def _configure(self, directory, root_override=""):
        return subprocess.run(
            [
                "bash", "-c",
                'source "$1"\n' + root_override
                + '\nconfigure_lazyprocess_directory "$2"',
                "lazyprocess-permission-test", str(ENTRYPOINT), str(directory),
            ],
            env={**os.environ, "DEV_USER": DEV_USER},
            capture_output=True,
            text=True,
            check=False,
        )

    def _metadata(self, path):
        metadata = path.stat()
        return (
            metadata.st_uid, metadata.st_gid,
            stat.S_IMODE(metadata.st_mode), metadata.st_ino,
        )

    def test_repairs_root_directory_without_changing_descendants(self):
        """修正根目錄後可重複執行，開發者可 chmod，子項原樣保留。"""
        directory = self._root_directory("lazyprocess")
        self.assertEqual(self._metadata(directory)[:3], (0, 0, SHARED_MODE))
        binary_directory = directory / "bin"
        subprocess.run(
            [
                "sudo", "-n", "install", "-d", "-o", DEV_USER, "-g", DEV_USER,
                "-m", format(PRIVATE_MODE, "o"), "--", str(binary_directory),
            ],
            check=True,
        )
        data_file = directory / "state.json"
        data_file.write_text(FILE_CONTENT, encoding="utf-8")
        data_file.chmod(FILE_MODE)
        subprocess.run(
            ["sudo", "-n", "chown", "root:root", "--", str(data_file)],
            check=True,
        )
        original_children = {
            path: self._metadata(path) for path in (binary_directory, data_file)
        }

        for execution in ("首次修正", "再次執行"):
            with self.subTest(execution=execution):
                result = self._configure(directory)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(
                    self._metadata(directory)[:3],
                    (self.developer.pw_uid, self.developer.pw_gid, PRIVATE_MODE),
                )
                subprocess.run(
                    [
                        "sudo", "-n", "-u", DEV_USER, "--", "chmod",
                        format(PRIVATE_MODE, "o"), "--", str(directory),
                    ],
                    check=True,
                )
                for path, original in original_children.items():
                    self.assertEqual(self._metadata(path), original)
                self.assertEqual(data_file.read_text(encoding="utf-8"), FILE_CONTENT)

    def test_rejects_symlink_without_changing_target(self):
        """拒絕符號連結根目錄，且不修改其目標。"""
        target = self._root_directory("target")
        directory = self.workspace / "lazyprocess"
        directory.symlink_to(target, target_is_directory=True)
        original_target = self._metadata(target)

        result = self._configure(directory)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(directory), result.stderr)
        self.assertTrue(directory.is_symlink())
        self.assertEqual(self._metadata(target), original_target)

    def test_root_operation_failure_stops_configuration(self):
        """root 安裝失敗必須停止初始化並保留失敗訊息。"""
        directory = self._root_directory("lazyprocess")
        original = self._metadata(directory)
        root_override = (
            'run_as_root() { printf "%s\\n" '
            f'"{ROOT_FAILURE_MESSAGE}" >&2; return {ROOT_FAILURE_STATUS}; }}'
        )

        result = self._configure(directory, root_override)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(ROOT_FAILURE_MESSAGE, result.stderr)
        self.assertEqual(self._metadata(directory), original)

    def test_rejects_successful_operation_that_does_not_fix_metadata(self):
        """系統回報成功但擁有者或模式未修正時，不得繼續啟動。"""
        for incorrect_field in ("owner", "mode"):
            with self.subTest(incorrect_field=incorrect_field):
                directory = self._root_directory(incorrect_field, PRIVATE_MODE)
                if incorrect_field == "mode":
                    subprocess.run(
                        [
                            "sudo", "-n", "chown", f"{DEV_USER}:{DEV_USER}",
                            "--", str(directory),
                        ],
                        check=True,
                    )
                    directory.chmod(SHARED_MODE)
                original = self._metadata(directory)

                result = self._configure(directory, "run_as_root() { return 0; }")

                self.assertNotEqual(result.returncode, 0)
                self.assertIn(str(directory), result.stderr)
                self.assertEqual(self._metadata(directory), original)


if __name__ == "__main__":
    unittest.main()
