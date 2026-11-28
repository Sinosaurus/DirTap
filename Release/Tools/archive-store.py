#!/usr/bin/env python3
"""Build a team-signed DirTap archive, or check an existing archive offline."""
import argparse
from datetime import datetime, timezone
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[2]
GROUPS = "com.apple.security.application-groups"
SANDBOX = "com.apple.security.app-sandbox"


def command(*args):
    return subprocess.check_output(args)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def check_website(address):
    if address:
        url = urlsplit(address)
        check(url.scheme == "https" and url.hostname and url.username is None and not url.query and not url.fragment,
              "网站根地址应为可匿名访问的 HTTPS 目录，例如 https://your-domain.com/dirtap")


def verify(archive, args):
    app = archive / "Products/Applications/DirTap.app"
    host_info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    host_id = host_info["CFBundleIdentifier"]
    team, group = args.team, args.app_group
    website = host_info.get("DirTapWebsiteRoot")
    check_website(website)
    check(not args.bundle_id or host_id == args.bundle_id, f"宿主 Bundle ID 与指定值不同：{host_id}")
    if args.website_root:
        check(website == args.website_root, "宿主的网站根地址与指定值不同")

    for bundle in (app, app / "Contents/PlugIns/FinderExtension.appex"):
        info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
        bundle_id = info["CFBundleIdentifier"]
        if bundle != app:
            check(bundle_id == host_id + ".FinderExtension", f"扩展 Bundle ID 与宿主不匹配：{bundle_id}")
        binary = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
        for arch in command("/usr/bin/lipo", "-archs", binary).decode().split():
            signed_xml = command("/usr/bin/codesign", "-d", "--arch", arch, "--entitlements", "-", "--xml", bundle)
            check(signed_xml, f"{bundle.name} ({arch}) 没有团队签入的权限")
            ent = plistlib.loads(signed_xml)
            signed_team = ent.get("com.apple.developer.team-identifier")
            groups = ent.get(GROUPS, [])
            team = team or signed_team
            group = group or (groups[0] if groups else None)
            check(team and team == signed_team, f"{bundle.name} ({arch}) 的签名团队缺失或不一致")
            check(group and groups and group == groups[0], f"{bundle.name} ({arch}) 的共享组缺失或不一致")
            check(ent.get(SANDBOX) is True, f"{bundle.name} ({arch}) 缺少 App Sandbox")
            if bundle == app:
                for key in ("com.apple.security.files.user-selected.read-only", "com.apple.security.files.bookmarks.app-scope"):
                    check(ent.get(key) is True, f"{bundle.name} ({arch}) 缺少权限 {key}")

        requirement = "anchor apple generic and certificate leaf[subject.OU] = " + json.dumps(team)
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--all-architectures",
                        "-R=" + requirement, bundle], check=True)
        profile_path = bundle / "Contents/embedded.provisionprofile"
        if group.startswith("group.") or profile_path.exists():
            check(profile_path.is_file(), f"{bundle.name} 缺少 App Group 所需的描述文件")
            profile = plistlib.loads(command("/usr/bin/security", "cms", "-D", "-i", profile_path))
            allowed = profile["Entitlements"]
            check(team in profile["TeamIdentifier"], f"{bundle.name} 描述文件的团队不匹配")
            expires = profile["ExpirationDate"].replace(tzinfo=timezone.utc)
            check(expires > datetime.now(timezone.utc), f"{bundle.name} 的描述文件已过期")
            check(any(fnmatchcase(group, pattern) for pattern in allowed.get(GROUPS, [])),
                  f"{bundle.name} 的描述文件未授权 {group}")
            app_id = allowed.get("com.apple.application-identifier") or allowed.get("application-identifier", "")
            check(any(fnmatchcase(f"{prefix}.{bundle_id}", app_id) for prefix in profile["ApplicationIdentifierPrefix"]),
                  f"{bundle.name} 的描述文件未授权 {bundle_id}")
        print(f"已验证 {bundle_id} · {team} · {group}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--output", type=Path, help="新归档路径（默认在 build/store 下按时间命名）")
    mode.add_argument("--verify", type=Path, help="只验证现有 .xcarchive")
    parser.add_argument("--team", help="Apple Developer Team ID")
    parser.add_argument("--bundle-id", help="已登记的宿主 Bundle ID")
    parser.add_argument("--app-group", help="两个目标共用的 App Group")
    parser.add_argument("--website-root", help="已发布的 HTTPS 网站根地址")
    args = parser.parse_args()
    check_website(args.website_root)
    if args.verify:
        verify(args.verify.resolve(), args)
        return

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    target = (args.output or ROOT / "build/store" / f"DirTap-{stamp}.xcarchive").resolve()
    check(not target.exists(), f"归档路径已存在：{target}")
    target.parent.mkdir(parents=True, exist_ok=True)
    overrides = {"DEVELOPMENT_TEAM": args.team, "RIGHTLAUNCH_BUNDLE_ID": args.bundle_id,
                 "RIGHTLAUNCH_APP_GROUP": args.app_group, "DIRTAP_WEBSITE_ROOT": args.website_root}
    settings = [f"{name}={value}" for name, value in overrides.items() if value is not None]
    env = os.environ.copy()
    if "DEVELOPER_DIR" not in env:
        selected = Path(command("/usr/bin/xcode-select", "-p").decode().strip())
        standard = Path("/Applications/Xcode.app/Contents/Developer")
        if not (selected / "usr/bin/xcodebuild").is_file() and (standard / "usr/bin/xcodebuild").is_file():
            env["DEVELOPER_DIR"] = str(standard)
    with tempfile.TemporaryDirectory(dir=target.parent) as stage:
        archive = Path(stage) / "DirTap.xcarchive"
        subprocess.run(["/usr/bin/xcodebuild", "-project", ROOT / "DirTap.xcodeproj", "-scheme", "DirTap",
                        "-configuration", "Release", "-destination", "generic/platform=macOS", "-archivePath", archive,
                        "ONLY_ACTIVE_ARCH=NO", "ARCHS=arm64 x86_64", "CODE_SIGNING_ALLOWED=YES", "CODE_SIGNING_REQUIRED=YES",
                        *settings, "archive"], env=env, check=True)
        verify(archive, args)
        archive.rename(target)
    print(f"签名归档：{target}\n请用 Xcode Organizer 验证 App Store Connect 分发签名与描述文件。")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"{Path(error.cmd[0]).name} 执行失败（{error.returncode}），请查看上方工具诊断。")
    except (OSError, KeyError, ValueError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"签名归档检查失败：{error}")
