import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path


class VisualBaselineUpdateTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.objects = self.root / "objects"
        self.objects.mkdir()
        scripts = self.root / "scripts"
        scripts.mkdir()
        for name in ("fetch_visual_baselines.sh", "update_visual_baselines.sh"):
            shutil.copy2(Path(__file__).resolve().parents[1] / name, scripts)
        self.manifest = self.root / ".github" / "visual-baselines.json"
        self.manifest.parent.mkdir()
        self.script = scripts / "update_visual_baselines.sh"

        self.target = "TaskSnapshotTests/testTaskDetail.checklist-light.png"
        self.other = "HomeSnapshotTests/testEmptyHome.empty.png"
        archive = self.root / "original.zip"
        with zipfile.ZipFile(archive, "w") as zipped:
            zipped.writestr(self.target, b"old detail")
            zipped.writestr(self.other, b"keep home")
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        archive.rename(self.objects / f"{digest}.zip")
        self.original = {"url": f"https://baselines.example/{digest}.zip", "sha256": digest}
        self.manifest.write_text(json.dumps(self.original))

        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        self.env = {
            **os.environ,
            "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
            "TEST_OBJECTS": str(self.objects),
            "TEST_SNAPSHOT": self.target,
            "VIKU_R2_BUCKET": "test-bucket",
            "VIKU_R2_ENDPOINT": "https://r2.example",
        }
        stubs = {
            "curl": """
                while [[ "$1" != --output ]]; do shift; done
                cp "$TEST_OBJECTS/${3##*/}" "$2"
            """,
            "xcodebuild": """
                if [[ "$1" == -version ]]; then
                  echo 'Xcode 26.2'
                  exit 0
                fi
                output="$TEST_RUNNER_VIKU_SNAPSHOT_DIRECTORY/$TEST_SNAPSHOT"
                mkdir -p "$(dirname "$output")"
                printf '%s' "${TEST_IMAGE:-new detail}" > "$output"
                exit "${TEST_XCODE_EXIT:-0}"
            """,
            "aws": """
                [[ "$1 $2" == "s3 cp" && "$4" == s3://test-bucket/* ]]
                cp "$3" "$TEST_OBJECTS/${4##*/}"
            """,
        }
        for command, body in stubs.items():
            executable = bin_dir / command
            executable.write_text(f"#!/bin/bash\nset -eu\n{body}")
            executable.chmod(0o755)

    def run_update(self, *args, **env):
        return subprocess.run(
            [self.script, *args],
            cwd=self.root,
            env={**self.env, **env},
            capture_output=True,
            text=True,
        )

    def candidate(self):
        folders = self.root.glob("DerivedData/VisualBaselineUpdates/update.*")
        return next(folders, None)

    def test_filtered_recording_can_be_activated_after_verified_upload(self):
        result = self.run_update("TaskSnapshotTests/testTaskDetail")
        self.assertEqual(result.returncode, 0, result.stderr)
        candidate = self.candidate()
        self.assertIsNotNone(candidate)
        proposal = json.loads((candidate / "visual-baselines.json").read_text())
        archive = candidate / f"{proposal['sha256']}.zip"
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), proposal["sha256"])
        with zipfile.ZipFile(archive) as zipped:
            self.assertEqual(zipped.read(self.target), b"new detail")
            self.assertEqual(zipped.read(self.other), b"keep home")

        published = self.objects / archive.name
        published.write_bytes(b"wrong content")
        result = self.run_update("--activate", candidate)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(json.loads(self.manifest.read_text()), self.original)

        shutil.copy2(archive, published)
        result = self.run_update("--activate", candidate)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.manifest.read_text()), proposal)

    def test_automatic_upload_activates_the_uploaded_zip(self):
        result = self.run_update("--upload", "TaskSnapshotTests/testTaskDetail")
        self.assertEqual(result.returncode, 0, result.stderr)
        published = json.loads(self.manifest.read_text())
        self.assertNotEqual(published, self.original)
        self.assertTrue((self.objects / f"{published['sha256']}.zip").is_file())

    def test_failed_or_unchanged_recording_creates_no_candidate(self):
        failed = self.run_update("TaskSnapshotTests/testTaskDetail", TEST_XCODE_EXIT="65")
        self.assertEqual(failed.returncode, 65)
        unchanged = self.run_update("TaskSnapshotTests/testTaskDetail", TEST_IMAGE="old detail")
        self.assertEqual(unchanged.returncode, 0, unchanged.stderr)
        self.assertIsNone(self.candidate())
        self.assertEqual(json.loads(self.manifest.read_text()), self.original)


if __name__ == "__main__":
    unittest.main()
