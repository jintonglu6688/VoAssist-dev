#!/usr/bin/env python3
"""用沙盒客户端与正式内嵌 XPC 服务验证普通声音，不注册服务、不安装助手、不访问用户方案。

先构建 VoAssistMac，再传入构建产物中的 App 路径。
本机 macOS 27 的普通声音在 ad hoc 沙盒中可能返回 invalidComponentID；
需在已登录的桌面终端传入 --identity YOUR_CERTIFICATE_SHA1 验证开发签名。
两个进程仅授予 App Sandbox，不授予独立后台服务的 Mach lookup 权限或 App Group。
"""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('app', type=Path)
parser.add_argument('--identity', default='-', help='签名身份，默认 ad hoc')
parser.add_argument("--latency", action="store_true", help="连续短句首音延迟测试")
args = parser.parse_args()
source = args.app / 'Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc'
assert source.is_dir(), source
with tempfile.TemporaryDirectory(prefix='voassist-native-probe-') as directory:
    work = Path(directory)
    app = work / 'NativeProbe.app'
    executable = app / 'Contents/MacOS/NativeProbe'
    executable.parent.mkdir(parents=True)
    xpc = app / 'Contents/XPCServices/VoAssistNativeSpeechService.xpc'
    shutil.copytree(source, xpc)
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': 'com.yxycode17.voassist.nativeprobe', 'CFBundleExecutable': 'NativeProbe',
        'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1'}))
    entitlements = work / 'sandbox.plist'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True}))
    main = work / 'main.swift'
    main.write_text((ROOT / 'Mac/SpeechService/SpeechRendering.swift').read_text() + '\n' +
                    (ROOT / 'Scripts/native-service-probe/Client.swift').read_text())
    subprocess.run(['swiftc', str(main), '-o', str(executable)], check=True)
    for bundle in [xpc, app]:
        subprocess.run(['codesign', '--force', '--sign', args.identity, '--entitlements', str(entitlements), str(bundle)], check=True)
    register = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
    subprocess.run([register, '-f', str(app)], check=True)
    try:
        subprocess.run([str(executable)] + (["--latency"] if args.latency else []), check=True, timeout=55)
    finally:
        subprocess.run([register, '-u', str(app)], check=True)
