#!/usr/bin/env python3
"""将已签名的完整 macOS 助手打包为可拖放安装的 DMG，包含自动更新安装器，不生成 ZIP。"""
import argparse
import hashlib
import os
import plistlib
import re
import subprocess
import tempfile
from pathlib import Path


REQUIRED_FILES = (
    "Contents/MacOS/旁白助手",
    "Contents/PlugIns/VoAssistMacVoice.appex/Contents/MacOS/VoAssistMacVoice",
    "Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc/Contents/MacOS/VoAssistNativeSpeechService",
    "Contents/Library/VoAssistSpeech/VoAssistSpeechService",
    "Contents/Library/VoAssistSpeech/TTSService.swift",
    "Contents/Library/LaunchAgents/com.zdyi.voassist.mac.voice.speech.plist",
)
COMPONENTS = (
    "",
    "Contents/PlugIns/VoAssistMacVoice.appex",
    "Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc",
    "Contents/Library/VoAssistSpeech/VoAssistSpeechService",
)


def run(*args):
    return subprocess.run([str(arg) for arg in args], check=True, capture_output=True)


def verify_app(app):
    with (app / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if info.get("CFBundleIdentifier") != "com.zdyi.voassist.mac":
        raise ValueError("所选应用不是 macOS 版旁白助手。")
    missing = [name for name in REQUIRED_FILES if not (app / name).is_file()]
    if missing:
        raise ValueError("应用缺少必需文件：" + "、".join(missing))
    run("codesign", "--verify", "--deep", "--strict", app)
    teams = set()
    for relative in COMPONENTS:
        component = app / relative
        run("codesign", "--verify", "--strict", component)
        details = run("codesign", "-dv", "--verbose=4", component).stderr.decode()
        team = next((line.split("=", 1)[1] for line in details.splitlines()
                     if line.startswith("TeamIdentifier=")), "")
        if not team or team == "not set":
            raise ValueError("请使用有效开发证书或 Developer ID 证书签名：" + str(component))
        entitlements = plistlib.loads(run("codesign", "-d", "--entitlements", ":-", component).stdout)
        if team + ".com.zdyi.voassist.mac" not in entitlements.get("com.apple.security.application-groups", []):
            raise ValueError("组件的 App Group 与签名团队不一致：" + str(component))
        teams.add(team)
    if len(teams) != 1:
        raise ValueError("App 与内嵌语音组件必须使用同一签名团队。")


def verify_installer(installer, app):
    with (installer / "Contents/Info.plist").open("rb") as file:
        if plistlib.load(file).get("CFBundleIdentifier") != "com.zdyi.voassist.mac.installer":
            raise ValueError("安装器标识不正确。")
    run("codesign", "--verify", "--deep", "--strict", installer)
    def team(bundle):
        return next(line for line in run("codesign", "-dv", "--verbose=4", bundle).stderr.decode().splitlines()
                    if line.startswith("TeamIdentifier="))
    if team(installer) != team(app):
        raise ValueError("安装器与助手的签名团队不一致。")
    payload = installer / "Contents/Resources/旁白助手.app"
    verify_app(payload)
    def manifest(root):
        result = {}
        for path in root.rglob("*"):
            key = str(path.relative_to(root))
            if path.is_symlink():
                result[key] = ("link", os.readlink(path))
            elif path.is_file():
                result[key] = ("file", hashlib.sha256(path.read_bytes()).hexdigest())
        return result
    if manifest(payload) != manifest(app):
        raise ValueError("安装器内嵌应用与镜像内应用不一致。")


def versioned_name(app):
    with (app.expanduser() / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    version = info.get("CFBundleShortVersionString", "")
    build = info.get("CFBundleVersion", "")
    if not all(isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", value)
               for value in (version, build)):
        raise ValueError("App 缺少有效版本号或构建号。")
    return f"旁白助手-{version}-{build}.dmg"


def package(app, output, replace=False, installer=None):
    app = app.expanduser().resolve()
    installer = (installer or app.parent / "安装旁白助手.app").expanduser().resolve()
    output = output.expanduser().absolute()
    if output.suffix.lower() != ".dmg":
        raise ValueError("输出文件必须使用 .dmg 扩展名。")
    if output.is_symlink() or (output.exists() and not output.is_file()):
        raise ValueError("输出路径不能是符号链接或目录。")
    if output.exists() and not replace:
        raise ValueError("镜像已存在；如需替换，请添加 --replace。")
    verify_app(app)
    verify_installer(installer, app)
    output.parent.mkdir(parents=True, exist_ok=True)
    # 在目标卷构建及验证临时镜像，成功后才发布，失败不破坏已有发布包。
    with tempfile.TemporaryDirectory(prefix=".voassist-dmg-", dir=output.parent) as folder:
        root = Path(folder)
        staging = root / "content"
        staging.mkdir()
        packaged_app = staging / "旁白助手.app"
        run("ditto", app, packaged_app)
        packaged_installer = staging / "安装旁白助手.app"
        run("ditto", installer, packaged_installer)
        verify_installer(packaged_installer, packaged_app)
        (staging / "Applications").symlink_to("/Applications", target_is_directory=True)
        verify_app(packaged_app)
        image = root / "旁白助手.dmg"
        print("正在生成 DMG…", flush=True)
        # hdiutil 兼容工程支持的 macOS 13 及更新版本。
        run("hdiutil", "create", "-volname", "旁白助手", "-srcfolder", staging, "-format", "UDZO", image)
        run("hdiutil", "verify", image)
        mount = root / "mount"
        mount.mkdir()
        try:
            run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image)
            verify_app(mount / packaged_app.name)
            verify_installer(mount / packaged_installer.name, mount / packaged_app.name)
            if not (mount / "Applications").is_symlink() or os.readlink(mount / "Applications") != "/Applications":
                raise ValueError("镜像缺少正确的“应用程序”快捷方式。")
        finally:
            if os.path.ismount(mount):
                run("hdiutil", "detach", mount)
        if replace:
            os.replace(image, output)
        else:
            # 排他发布：防止打包期间出现同名文件而被覆盖。
            os.link(image, output)
            image.unlink()
    print("镜像及内嵌应用签名验证通过：" + str(output))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="已签名的旁白助手.app 路径")
    parser.add_argument("--installer", type=Path, help="已签名安装器路径，默认与助手 App 在同一目录")
    destination = parser.add_mutually_exclusive_group()
    destination.add_argument("--output", type=Path, help="自定义完整输出镜像路径")
    destination.add_argument("--output-dir", type=Path, default=Path("build/MacDistribution"), help="输出目录，默认根据 App 版本号和构建号命名")
    parser.add_argument("--replace", action="store_true", help="验证成功后替换已有同名镜像")
    args = parser.parse_args()
    try:
        output = args.output or args.output_dir / versioned_name(args.app)
        package(args.app, output, args.replace, args.installer)
    except subprocess.CalledProcessError as error:
        parser.exit(1, "打包失败：" + error.stderr.decode(errors="replace") + "\n")
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.exit(1, "打包失败：" + str(error) + "\n")


if __name__ == "__main__":
    main()
