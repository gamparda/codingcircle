import json
import os
from pathlib import Path
import stat
import sys
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[1]
UPDATER = REPO / "server" / "linux" / "update-server.sh"
UNIT = REPO / "server" / "linux" / "catwar-update.service"
GIT_ATTRIBUTES = REPO / ".gitattributes"
BASH = Path(r"C:\Program Files\Git\usr\bin\bash.exe") if os.name == "nt" else Path("/bin/bash")


def run(*args, cwd=None, env=None, check=False):
    return subprocess.run(
        [str(arg) for arg in args],
        cwd=cwd,
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=check,
    )


class LinuxUpdaterSecurityTests(unittest.TestCase):
    def test_linux_deployment_files_are_checked_out_with_lf_endings(self):
        attributes = GIT_ATTRIBUTES.read_text(encoding="utf-8")
        self.assertIn("server/linux/*.sh text eol=lf", attributes)
        self.assertIn("server/linux/*.service text eol=lf", attributes)
        self.assertIn("server/linux/*.timer text eol=lf", attributes)

    def test_systemd_runs_immutable_installed_updater(self):
        unit = UNIT.read_text(encoding="utf-8")
        self.assertIn("ExecStart=/usr/local/libexec/catwar/update-server.sh", unit)
        self.assertNotIn("ExecStart=/opt/catwar/app/", unit)

    def test_root_operated_paths_are_validated_before_creation_or_lock_open(self):
        text = UPDATER.read_text(encoding="utf-8")
        self.assertIn("validate_root_paths", text)
        definition = text.index("validate_root_paths()")
        call = text.index("\nvalidate_root_paths\n", definition) + 1
        creation = text.index('install -d -o root -g root -m 0700 -- "$CONTROL_DIR"')
        lock_open = text.index('exec 9>"$LOCK_FILE"')
        self.assertLess(call, creation)
        self.assertLess(call, lock_open)
        for path in ("APP_DIR", "RELEASES_DIR", "CONTROL_DIR", "LOCK_FILE"):
            self.assertIn(path, text[definition:call])

    def test_updater_uses_separate_root_control_directory(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn("/var/lib/catwar-updater", script)
        self.assertIn("trusted-commit", script)
        self.assertNotIn('mktemp "$STATE_DIR/', script)

    def test_drain_marker_is_created_without_root_file_access(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn('run_as_service_user /usr/bin/touch -- "$pending_file"', script)
        self.assertNotIn('chown catwar:catwar "$pending_file"', script)
        self.assertIn('[[ ! -L "$STATE_DIR" ]]', script)

    def test_staged_tree_is_readable_and_traversable_by_service_user(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn('chmod -R a-w,a+rX -- "$staging_dir"', script)

    def test_staged_tree_is_imported_without_root_executing_checkout_code(self):
        script = UPDATER.read_text(encoding="utf-8")
        checkout = script.index('checkout --quiet --detach "$target_commit"')
        reject_existing_import_dir = script.index(
            '[[ ! -e "$staging_dir/.godot" && ! -L "$staging_dir/.godot" ]] || fail "staged checkout controls .godot path"',
            checkout,
        )
        import_dir = script.index(
            'install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 0700 -- "$staging_dir/.godot"',
            reject_existing_import_dir,
        )
        import_run = script.index(
            'run_as_service_user "$GODOT_BIN" --headless --path "$staging_dir" --import',
            import_dir,
        )
        seal = script.index('chown -hR root:root -- "$staging_dir"', import_run)
        self.assertLess(checkout, import_dir)
        self.assertLess(import_dir, import_run)
        self.assertLess(import_run, seal)

    def test_untrusted_checkout_is_never_executed_as_root(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn('run_as_service_user "$GODOT_BIN" --headless', script)
        self.assertIn(
            'run_as_service_user "$0" --validate-update-graph "$test_dir"',
            script,
        )
        self.assertNotIn("GODOT_SILENCE_ROOT_WARNING=1", script)

    def test_deprecated_github_manifest_signing_path_is_removed(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertNotIn("verify_manifest", script)
        self.assertNotIn("MANIFEST_SIGNATURE_URL", script)
        self.assertNotIn("CATWAR_UPDATE_PUBLIC_KEY", script)

    def test_manifest_update_path_does_not_require_detached_signature(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn('target_commit=$(read_manifest_commit "$manifest_file")', script)
        runtime = script[script.index('curl --fail --silent --show-error --location'):]
        self.assertNotIn('"$MANIFEST_SIGNATURE_URL"', runtime)
        self.assertNotIn('target_commit=$(verify_manifest', runtime)

    def test_update_graph_rejects_downgrades_and_non_main_commits(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            run("git", "init", "-q", "-b", "main", repo, check=True)
            run("git", "config", "user.email", "security-test@example.invalid", cwd=repo, check=True)
            run("git", "config", "user.name", "Security Test", cwd=repo, check=True)
            tracked = repo / "tracked"
            tracked.write_text("one", encoding="utf-8")
            run("git", "add", "tracked", cwd=repo, check=True)
            run("git", "commit", "-qm", "one", cwd=repo, check=True)
            first = run("git", "rev-parse", "HEAD", cwd=repo, check=True).stdout.strip()
            tracked.write_text("two", encoding="utf-8")
            run("git", "commit", "-qam", "two", cwd=repo, check=True)
            second = run("git", "rev-parse", "HEAD", cwd=repo, check=True).stdout.strip()
            run("git", "update-ref", "refs/remotes/origin/main", second, cwd=repo, check=True)

            forward = run(BASH, UPDATER, "--validate-update-graph", repo, first, second)
            self.assertEqual(forward.returncode, 0, forward.stderr)
            downgrade = run(BASH, UPDATER, "--validate-update-graph", repo, second, first)
            self.assertNotEqual(downgrade.returncode, 0)

            run("git", "checkout", "-qb", "side", first, cwd=repo, check=True)
            tracked.write_text("side", encoding="utf-8")
            run("git", "commit", "-qam", "side", cwd=repo, check=True)
            side = run("git", "rev-parse", "HEAD", cwd=repo, check=True).stdout.strip()
            off_main = run(BASH, UPDATER, "--validate-update-graph", repo, first, side)
            self.assertNotEqual(off_main.returncode, 0)

    def test_readiness_requires_configured_port_owned_by_service_main_pid(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertNotIn(":7777", script)
        self.assertIn("MainPID", script)
        with tempfile.TemporaryDirectory() as td:
            bindir = Path(td)
            systemctl = bindir / "systemctl"
            ss = bindir / "ss"
            systemctl.write_text(
                "#!/usr/bin/env bash\n"
                "if [[ $1 == is-active ]]; then exit 0; fi\n"
                "if [[ $1 == show ]]; then printf '4242\\n'; exit 0; fi\n"
                "exit 1\n",
                encoding="utf-8",
            )
            ss.write_text(
                "#!/usr/bin/env bash\n"
                "printf 'UNCONN 0 0 0.0.0.0:8123 0.0.0.0:* users:((\\\"godot\\\",pid=4242,fd=7))\\n'\n",
                encoding="utf-8",
            )
            systemctl.chmod(systemctl.stat().st_mode | stat.S_IXUSR)
            ss.chmod(ss.stat().st_mode | stat.S_IXUSR)
            env = os.environ.copy()
            env["PATH"] = str(bindir) + os.pathsep + env["PATH"]
            ready = run(BASH, UPDATER, "--check-readiness", "catwar-server.service", "8123", env=env)
            self.assertEqual(ready.returncode, 0, ready.stderr)
            wrong_port = run(BASH, UPDATER, "--check-readiness", "catwar-server.service", "9000", env=env)
            self.assertNotEqual(wrong_port.returncode, 0)
            ss.write_text(
                "#!/usr/bin/env bash\n"
                "printf 'UNCONN 0 0 0.0.0.0:8123 0.0.0.0:* users:((\\\"other\\\",pid=9999,fd=7))\\n'\n",
                encoding="utf-8",
            )
            wrong_pid = run(BASH, UPDATER, "--check-readiness", "catwar-server.service", "8123", env=env)
            self.assertNotEqual(wrong_pid.returncode, 0)
            ss.write_text(
                "#!/usr/bin/env bash\n"
                "printf 'UNCONN 0 0 0.0.0.0:8123 0.0.0.0:* users:((\\\"other\\\",pid=9999,fd=7))\\n'\n"
                "printf 'UNCONN 0 0 0.0.0.0:9000 0.0.0.0:* users:((\\\"godot\\\",pid=4242,fd=7))\\n'\n",
                encoding="utf-8",
            )
            split_evidence = run(BASH, UPDATER, "--check-readiness", "catwar-server.service", "8123", env=env)
            self.assertNotEqual(split_evidence.returncode, 0)

    def _manifest(self, directory, **overrides):
        manifest = {
            "commit": "a" * 40,
            "desktop_pack_version": "0.16.0",
            "desktop_pack_commit": "a" * 40,
            "desktop_pack_sha256": "b" * 64,
            "desktop_pack_url": "https://gamparda.github.io/codingcircle/CatWarDesktop.pck",
        }
        manifest.update(overrides)
        path = Path(directory) / "manifest.json"
        path.write_text(json.dumps(manifest), encoding="utf-8")
        return path

    def test_pack_manifest_is_read_only_when_every_field_is_valid(self):
        env = os.environ.copy()
        env["CATWAR_PYTHON_BIN"] = sys.executable
        with tempfile.TemporaryDirectory() as directory:
            good = run(BASH, UPDATER, "--read-pack-manifest", self._manifest(directory), env=env)
            self.assertEqual(good.returncode, 0, good.stderr)
            self.assertEqual(good.stdout.split(), ["a" * 40, "0.16.0", "a" * 40, "b" * 64, "https://gamparda.github.io/codingcircle/CatWarDesktop.pck"])
            for bad in (
                {"desktop_pack_commit": "c" * 40},
                {"desktop_pack_sha256": "xyz"},
                {"desktop_pack_version": "latest"},
                {"desktop_pack_url": "https://x/a b.pck"},
                {"desktop_pack_url": "https://x/a\'b.pck"},
                {"commit": "short"},
            ):
                result = run(BASH, UPDATER, "--read-pack-manifest", self._manifest(directory, **bad), env=env)
                self.assertNotEqual(result.returncode, 0, bad)

    def test_pack_mode_never_clones_or_imports_and_verifies_before_installing(self):
        script = UPDATER.read_text(encoding="utf-8")
        self.assertIn('UPDATE_MODE="${CATWAR_UPDATE_MODE:-git}"', script)
        body = script.split("build_pack_staging() {", 1)[1].split("\nbuild_git_staging() {", 1)[0]
        for forbidden in ("git clone", "--import", "run_tests.gd", "checkout"):
            self.assertNotIn(forbidden, body)
        order = [
            "validate_update_graph",
            "--proto '=https'",
            "--max-filesize",
            "sha256sum",
            "run_as_service_user",
            "pack_selfcheck.gd",
            'install -o root -g root -m 0644 -- "$download" "$staging_dir/server.pck"',
        ]
        positions = [body.index(item) for item in order]
        self.assertEqual(positions, sorted(positions), "history check, download, hash, selfcheck, then a root-owned install")
        self.assertIn('[[ "$pack_url" == "$PACK_URL" ]]', body)
        self.assertIn("pack was not built from the manifest commit", body)

    def test_pack_mode_installs_only_with_a_battle_engine_that_loads(self):
        # Battles run only in the native engine: a server installed without it (an updater from before engine
        # downloads) hosted no battle and its result checks never finished.
        body = UPDATER.read_text(encoding="utf-8").split("build_pack_staging() {", 1)[1].split("\nbuild_git_staging() {", 1)[0]
        self.assertIn("update manifest publishes no native battle engine", body)
        self.assertIn('[[ "$native_url" == "$NATIVE_URL" ]]', body)
        order = [
            'native_fields=$(read_native_manifest "$manifest_file")',
            '[[ "$actual" == "$native_sha" ]]',
            'CATWAR_NATIVE_LIB="$test_dir/libbattle_native.linux.x86_64.so"',
            "pack_selfcheck.gd",
            'install -o root -g root -m 0644 -- "$native_download" "$staging_dir/libbattle_native.linux.x86_64.so"',
        ]
        positions = [body.index(item) for item in order]
        self.assertEqual(positions, sorted(positions), "engine download, hash, self-check with it, then a root-owned install")
        selfcheck = (REPO / "tests" / "pack_selfcheck.gd").read_text(encoding="utf-8")
        self.assertIn("BattleModel.native_available()", selfcheck)
        wrapper = (REPO / "server" / "linux" / "run-server.sh").read_text(encoding="utf-8")
        self.assertIn('export CATWAR_NATIVE_LIB="$APP_DIR/libbattle_native.linux.x86_64.so"', wrapper)

    def test_service_wrapper_prefers_the_pack_and_falls_back_to_the_checkout(self):
        wrapper = (REPO / "server" / "linux" / "run-server.sh").read_text(encoding="utf-8")
        self.assertLess(wrapper.index("--main-pack"), wrapper.index("--path"))
        self.assertIn("server.pck", wrapper)

    def test_first_pack_mode_run_converts_a_current_checkout(self):
        script = UPDATER.read_text(encoding="utf-8")
        gate = script.split('if [[ "$target_commit" == "$current_commit"', 1)[1].split("fi\n", 1)[0]
        self.assertIn('"$convert_to_pack" -eq 0', gate)
        self.assertIn('[[ "$UPDATE_MODE" == pack && ! -e "$APP_DIR/server.pck" ]]', script)
        self.assertLess(script.index("convert_to_pack=0"), script.index('if [[ "$target_commit" == "$current_commit"'))


if __name__ == "__main__":
    unittest.main()
