#!/usr/bin/env python3
"""将已签名的完整 macOS 助手打包为可拖放安装的 DMG，不生成安装器或 ZIP。"""
import argparse
import os
import plistlib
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


def package(app, output, replace=False):
    app = app.expanduser().resolve()
    output = output.expanduser().absolute()
    if output.suffix.lower() != ".dmg":
        raise ValueError("输出文件必须使用 .dmg 扩展名。")
    if output.is_symlink() or (output.exists() and not output.is_file()):
        raise ValueError("输出路径不能是符号链接或目录。")
    if output.exists() and not replace:
        raise ValueError("镜像已存在；如需替换，请添加 --replace。")
    verify_app(app)
    output.parent.mkdir(parents=True, exist_ok=True)
    # 在目标卷构建及验证临时镜像，成功后才发布，失败不破坏已有发布包。
    with tempfile.TemporaryDirectory(prefix=".voassist-dmg-", dir=output.parent) as folder:
        root = Path(folder)
        staging = root / "content"
        staging.mkdir()
        packaged_app = staging / "旁白助手.app"
        run("ditto", app, packaged_app)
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
    parser.add_argument("--output", type=Path, default=Path("build/MacDistribution/旁白助手.dmg"), help="输出镜像路径")
    parser.add_argument("--replace", action="store_true", help="验证成功后替换已有同名镜像")
    args = parser.parse_args()
    try:
        package(args.app, args.output, args.replace)
    except subprocess.CalledProcessError as error:
        parser.exit(1, "打包失败：" + error.stderr.decode(errors="replace") + "\n")
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.exit(1, "打包失败：" + str(error) + "\n")


if __name__ == "__main__":
    main()
