"""Exercise the actual batch updater against disposable Git repositories."""

import os
import subprocess
import sys
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(sys.platform != "win32", reason="Windows batch updater")
ROOT = Path(__file__).resolve().parents[1]
BRANCH = "integration/all-features"


def git(path, *args):
    return subprocess.check_output(["git", "-C", str(path), *args], text=True).strip()


@pytest.fixture
def checkout(tmp_path):
    remote = tmp_path / "fork origin"
    remote.mkdir()
    git(remote, "init", "-b", BRANCH)
    git(remote, "config", "user.name", "Updater test")
    git(remote, "config", "user.email", "updater@example.invalid")
    (remote / "tracked.txt").write_text("installed")
    git(remote, "add", ".")
    git(remote, "commit", "-m", "installed")
    local = tmp_path / "user checkout"
    subprocess.run(["git", "clone", str(remote), str(local)], check=True, capture_output=True)
    git(local, "config", "user.name", "Updater test")
    git(local, "config", "user.email", "updater@example.invalid")
    (remote / "tracked.txt").write_text("published update")
    git(remote, "commit", "-am", "published update")
    published = git(remote, "rev-parse", "HEAD")
    source = (ROOT / "01_install_update_boundary-lab.bat").read_text()
    body = source[source.index("\n:UPDATE_BRANCH\n") + 1 :]
    harness = tmp_path / "update-test.bat"
    harness.write_text(
        "@echo off\nsetlocal EnableExtensions DisableDelayedExpansion\n"
        "call :UPDATE_BRANCH\nexit /b %errorlevel%\n"
        ":ENSURE_GIT\nexit /b 0\n" + body
    )

    def update():
        env = {**os.environ, "PROJECT_DIR": str(local), "REPO_URL": str(remote), "TARGET_BRANCH": BRANCH}
        return subprocess.run(["cmd.exe", "/d", "/c", str(harness)], env=env, capture_output=True, text=True)

    return local, published, update


def test_fast_forwards_to_published_branch_tip(checkout):
    local, published, update = checkout
    (local / "user-project.blab.json").write_text("user data")
    result = update()
    assert result.returncode == 0, result.stdout + result.stderr
    assert git(local, "rev-parse", "HEAD") == published
    assert git(local, "branch", "--show-current") == BRANCH
    assert (local / "user-project.blab.json").read_text() == "user data"
    assert update().returncode == 0  # An up-to-date checkout stays updateable.


@pytest.mark.parametrize("state", ["dirty", "staged", "feature", "unpublished", "detached"])
def test_preserves_developer_work(checkout, state):
    local, published, update = checkout
    if state == "feature":
        git(local, "switch", "-c", "feature/work")
    elif state == "detached":
        git(local, "checkout", "--detach")
    else:
        (local / "tracked.txt").write_text("local work")
        if state != "dirty":
            git(local, "add", ".")
        if state == "unpublished":
            git(local, "commit", "-m", "local work")
    before = git(local, "rev-parse", "HEAD")
    result = update()
    assert result.returncode != 0
    assert git(local, "rev-parse", "HEAD") == before
    if state in ("dirty", "staged", "unpublished"):
        assert (local / "tracked.txt").read_text() == "local work"
