import importlib.util
import json
import pathlib
import re
import subprocess
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class ReleasePolicyTest(unittest.TestCase):
    def test_pull_requests_run_full_checks_without_publishing(self):
        workflow = (ROOT / ".github" / "workflows" / "build-and-deploy.yml").read_text(encoding="utf-8")
        self.assertIn("  pull_request:", workflow.split("permissions:", 1)[0])
        for job in ("build-windows", "build-android", "publish", "deploy"):
            body = workflow.split(f"\n  {job}:\n", 1)[1]
            self.assertTrue(body.lstrip().startswith("if: github.event_name != 'pull_request'"), job)

    def test_release_json_is_the_single_version_source(self):
        release = json.loads((ROOT / "release.json").read_text(encoding="utf-8"))
        for key in ("content_version", "windows_version", "android_binary_version"):
            self.assertRegex(release[key], r"^\d+\.\d+\.\d+$", key)
        result = subprocess.run([sys.executable, str(ROOT / "tools" / "release_meta.py"), "check"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, "generated version files drifted: run `python tools/release_meta.py sync`: " + result.stdout)

    def test_workflow_reads_versions_from_release_json(self):
        workflow = (ROOT / ".github" / "workflows" / "build-and-deploy.yml").read_text(encoding="utf-8")
        self.assertIn("tools/release_meta.py github-env", workflow)
        self.assertNotRegex(workflow, r'\$(content|windows)Version = "\d')
        self.assertNotRegex(workflow, r'\$androidBinaryVersion = "\d')
        self.assertIn("python tools/run_suite.py ${{ matrix.suite }}", workflow)
        suites = json.loads((ROOT / "tests" / "suites.json").read_text(encoding="utf-8"))
        default = [name for name in suites if name not in ("render", "production")]
        matrix = re.search(r"suite: \[([^\]]+)\]", workflow).group(1)
        self.assertEqual([item.strip() for item in matrix.split(",")], default, "CI matrix must list every default suite")
        # Builds run alongside the tests, but nothing is published until every suite has passed.
        self.assertIn("needs: [build-native, tests, multiplayer-preview, build-windows, build-linux, build-android]", workflow.split("\n  publish:\n", 1)[1])
        # Only main releases: a manual run on another branch must never reach the update channel.
        for job in ("publish", "deploy"):
            body = workflow.split(f"\n  {job}:\n", 1)[1]
            self.assertTrue(body.lstrip().startswith("if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'"), job)
        self.assertIn("needs: [publish]", workflow.split("\n  deploy:\n", 1)[1])
        # Each build stamps the commit, so shipped game data matches the published pack and needs no download.
        self.assertIn('release_meta.py sync "${{ github.sha }}"', workflow.split("\n  build-android:\n", 1)[1].split("\n  publish:\n", 1)[0])
        self.assertIn("--export-pack Android dist/CatWarContent.pck", workflow)
        self.assertIn('--export-pack "Windows Desktop" dist/CatWarDesktop.pck', workflow)
        self.assertIn("desktop_pack_version = $env:CONTENT_VERSION", workflow)
        self.assertIn("desktop_pack_sha256 = $desktopSha", workflow)
        self.assertIn('"--export-release", "Android", "dist/CatWar.apk"', workflow)
        self.assertIn("-ContentVersion $env:CONTENT_VERSION", workflow)
        self.assertIn("version = $env:WINDOWS_VERSION", workflow)
        # Old apps block on android_binary_version, so it carries the oldest app that still plays this data;
        # a newer app that only brings speed-ups is offered as android_latest_binary_version.
        self.assertIn("android_binary_version = $env:ANDROID_MIN_BINARY_VERSION", workflow)
        self.assertIn("android_latest_binary_version = $env:ANDROID_BINARY_VERSION", workflow)
        self.assertIn("content_pack_version = $env:CONTENT_VERSION", workflow)

    def test_tagged_releases_are_immutable(self):
        workflow = (ROOT / ".github" / "workflows" / "build-and-deploy.yml").read_text(encoding="utf-8")
        self.assertNotIn("--clobber", workflow, "a published version tag must never be overwritten")
        self.assertNotIn("gh release upload", workflow)
        self.assertIn("gh release create $tag", workflow)
        self.assertRegex(workflow, r"actions/upload-artifact@v[0-9]+")
        self.assertIn("dev-build", workflow)

    def test_windows_build_tool_reads_release_json(self):
        build_script = (ROOT / "tools" / "build_release.ps1").read_text(encoding="utf-8")
        self.assertIn("release_meta.py", build_script)
        self.assertNotIn("binary_version = $BinaryVersion", build_script)

    def test_android_notice_displays_required_binary_version(self):
        overlay = (ROOT / "scripts" / "screens" / "UpdateOverlay.gd").read_text(encoding="utf-8")
        notice = overlay.split("static func _show_android_apk_notice(main, optional: bool = false) -> void:", 1)[1].split("\nstatic func ", 1)[0]
        self.assertIn("main._on_update_started(main.build_binary_version())", notice)

    def test_android_min_binary_version(self):
        spec = importlib.util.spec_from_file_location("release_meta", ROOT / "tools" / "release_meta.py")
        meta = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(meta)
        release = meta.load()
        self.assertLessEqual(meta.as_tuple(release["android_min_binary_version"]), meta.as_tuple(release["android_binary_version"]))
        info = json.loads((ROOT / "build_info.json").read_text(encoding="utf-8"))
        self.assertEqual(info["binary_min_version"], release["android_min_binary_version"])
        self.assertIn(f"ANDROID_MIN_BINARY_VERSION={release['android_min_binary_version']}", meta.github_env(release))
        main = (ROOT / "scripts" / "Main.gd").read_text(encoding="utf-8")
        self.assertIn("apk_update_required(OS.get_name(), app_version, build_min_binary_version())", main)

    def test_pck_localization_does_not_require_a_new_global_class_cache(self):
        localized_scripts = [
            "BattleModel.gd",
            "BattleView.gd",
            "ContentUpdater.gd",
            "Main.gd",
            "NetworkController.gd",
            "SaveData.gd",
            "ServerAI.gd",
            "UpdateManager.gd",
        ]
        preload_line = 'const Localization = preload("res://scripts/Localization.gd")'
        for name in localized_scripts:
            source = (ROOT / "scripts" / name).read_text(encoding="utf-8")
            self.assertIn(preload_line, source, name)
        for path in sorted((ROOT / "scripts" / "screens").glob("*.gd")):
            source = path.read_text(encoding="utf-8")
            if "Localization." in source:
                self.assertIn(preload_line, source, path.name)
            self.assertNotIn("class_name", source, path.name)
        localization_source = (ROOT / "scripts" / "Localization.gd").read_text(encoding="utf-8")
        self.assertNotIn("class_name Localization", localization_source)


if __name__ == "__main__":
    unittest.main()
