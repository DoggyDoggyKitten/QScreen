"""Run only on an ephemeral GitHub-hosted Mac. The control installs a real saver."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

if (os.environ.get("GITHUB_ACTIONS"), os.environ.get("RUNNER_ENVIRONMENT"),
        os.environ.get("RUNNER_OS")) != ("true", "github-hosted", "macOS"):
    raise SystemExit("Requires a fresh GitHub-hosted macOS runner.")

here = Path(__file__).resolve().parent
root = here.parents[2]
dest = Path.home() / "Library/Screen Savers/QScreen.saver"
shared = Path("/Library/Screen Savers/QScreen.saver")
assert not any(p.exists() for p in (dest, shared, Path("/Applications/QScreen.app"),
                                    Path.home() / "Applications/QScreen.app"))

with tempfile.TemporaryDirectory() as tmp:
    stage = Path(tmp)
    for folder in ("App", "Shared", "ScreenSaver", "scripts", "docs"):
        shutil.copytree(root / folder, stage / folder)
    shutil.copy2(root / "LICENSE", stage)
    shutil.copy2(here / "Entry.swift", stage / "App/Entry.swift")
    subprocess.run(["bash", "scripts/build.sh"], cwd=stage, check=True)
    evidence = {"os": subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip(),
                "systemSaverPresentBefore": False, "lockAttempted": False}
    for name in ("sandbox", "control"):
        app = stage / (name + ".app")
        shutil.copytree(stage / "build/QScreen.app", app)
        info = app / "Contents/Info.plist"
        identifier = "com.qscreen.cleaninstall." + name
        info.write_bytes(plistlib.dumps(dict(plistlib.loads(info.read_bytes()), CFBundleIdentifier=identifier)))
        args = ["--entitlements", str(here.parent / "Sandbox.entitlements")] if name == "sandbox" else []
        subprocess.run(["codesign", "--force", "--sign", "-", *args, str(app)], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
        assert not dest.exists() and not shared.exists()
        output = subprocess.check_output([str(app / "Contents/MacOS/QScreen")], timeout=60)
        report = json.loads(output)
        report["systemSaverPresentAfter"] = (dest / "Contents/MacOS/QScreen").is_file()
        evidence[name] = report
        print(json.dumps({name: report}), flush=True)
        assert not report["installedBefore"]
        if name == "sandbox":
            assert report["containerID"] == identifier
            if report["systemSaverPresentAfter"]:
                raise RuntimeError("Installation reached the real saver directory. Re-evaluate the lock test.")
        else:
            assert report["installedAfter"] and report["systemSaverPresentAfter"], "Control installation failed"
    Path(os.environ["GITHUB_STEP_SUMMARY"]).write_text(
        "First install on a fresh Mac\n\n```json\n" + json.dumps(evidence, indent=2) + "\n```\n")
