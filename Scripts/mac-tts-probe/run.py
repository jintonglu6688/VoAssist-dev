#!/usr/bin/env python3
"""在临时目录验证沙盒客户端→LaunchAgent→Swift 脚本，无需安装完整助手。"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tempfile
import time

SOURCE = Path(__file__).resolve().parent
LSREGISTER = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
NAME = 'com.yxycode17.voassist.architecture-probe'
DOMAIN = f'gui/{os.getuid()}'


def run(*args, **kwargs):
    return subprocess.run(list(map(str, args)), check=True, **kwargs)


def build_extension(work, entitlements):
    host = work / 'ProbeHost.app'
    appex = host / 'Contents/PlugIns/ProbeExtension.appex'
    (appex / 'Contents/MacOS').mkdir(parents=True)
    (host / 'Contents/MacOS').mkdir(parents=True)
    combined = work / 'Extension.swift'
    combined.write_text((SOURCE / 'Protocol.swift').read_text() + '\n' + (SOURCE / 'Extension.swift').read_text())
    run('/usr/bin/swiftc', '-parse-as-library', combined, '-module-name', 'ProbeExtension',
        '-framework', 'AppKit', '-Xlinker', '-e', '-Xlinker', '_NSExtensionMain',
        '-o', appex / 'Contents/MacOS/ProbeExtension')
    run('/usr/bin/swiftc', SOURCE / 'ExtensionHost.swift', '-o', host / 'Contents/MacOS/ProbeHost')
    (appex / 'Contents/Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': 'com.yxycode17.voassist.probehost.voice', 'CFBundleExecutable': 'ProbeExtension',
        'CFBundlePackageType': 'XPC!', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '1.0',
        'NSExtension': {'NSExtensionPointIdentifier': 'com.apple.AudioUnit',
                       'NSExtensionPrincipalClass': 'ProbeFactory',
                       'NSExtensionAttributes': {'AudioComponents': [{'type': 'ausp', 'subtype': 'VtPr',
                           'manufacturer': 'YxyP', 'name': 'VoAssist: Architecture Probe', 'version': 1,
                           'sandboxSafe': True, 'tags': ['Speech Synthesizer']}]}}}))
    (host / 'Contents/Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': 'com.yxycode17.voassist.probehost', 'CFBundleExecutable': 'ProbeHost',
        'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleName': 'ProbeHost', 'CFBundleSupportedPlatforms': ['MacOSX']}))
    run('/usr/bin/codesign', '--force', '--sign', '-', '--entitlements', entitlements, appex)
    run('/usr/bin/codesign', '--force', '--sign', '-', '--entitlements', entitlements, host)
    return host, appex


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--appex', action='store_true', help='额外加载临时语音扩展，结束后撤销登记')
    parser.add_argument('--only-appex', action='store_true', help='仅复测扩展链路')
    args = parser.parse_args()
    def interrupted(signum, frame):
        raise SystemExit(128 + signum)
    signal.signal(signal.SIGTERM, interrupted)
    work = Path(tempfile.mkdtemp(prefix='voassist-tts-probe-'))
    print(f'测试目录：{work}', flush=True)
    app = work / 'ProbeClient.app'
    executable = app / 'Contents/MacOS/ProbeClient'
    executable.parent.mkdir(parents=True)
    registered = False
    extension = None
    host = None
    child_pids = set()
    try:
        for name, output in [('Broker', work / 'broker'), ('Client', executable)]:
            combined = work / f'{name}.swift'
            combined.write_text((SOURCE / 'Protocol.swift').read_text() + '\n' + (SOURCE / f'{name}.swift').read_text())
            run('/usr/bin/swiftc', combined, '-o', output)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'com.yxycode17.voassist.probeclient',
            'CFBundleExecutable': 'ProbeClient', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1'}))
        entitlements = work / 'client.entitlements'
        entitlements.write_bytes(plistlib.dumps({
            'com.apple.security.app-sandbox': True,
            'com.apple.security.temporary-exception.mach-lookup.global-name': [NAME]}))
        run('/usr/bin/codesign', '--force', '--sign', '-', work / 'broker')
        run('/usr/bin/codesign', '--force', '--sign', '-', '--entitlements', entitlements, app)
        agent = work / 'agent.plist'
        agent.write_bytes(plistlib.dumps({
            'Label': NAME, 'ProgramArguments': [str(work / 'broker'), str(SOURCE / 'TTSService.swift')],
            'MachServices': {NAME: True}, 'StandardErrorPath': str(work / 'broker.stderr'),
            'StandardOutPath': str(work / 'broker.stdout')}))
        direct = run(executable, '--direct-script', capture_output=True, text=True, timeout=30)
        (work / 'sandbox-direct.json').write_text(direct.stdout)
        print('沙盒直接执行对照：' + direct.stdout, flush=True)
        swift = run('/usr/bin/xcrun', '--find', 'swift', capture_output=True, text=True).stdout.strip()
        resolved = run(executable, '--direct-script', swift, capture_output=True, text=True, timeout=30)
        (work / 'sandbox-resolved-swift.json').write_text(resolved.stdout)
        print('沙盒直接执行工具链路径对照：' + resolved.stdout, flush=True)
        # 不覆盖已有注册；失败时也不会注销别人的服务。
        run('/bin/launchctl', 'bootstrap', DOMAIN, agent)
        registered = True
        if not args.only_appex:
            outcome = run(executable, capture_output=True, text=True, timeout=150)
            (work / 'result.json').write_text(outcome.stdout)
            report = json.loads(outcome.stdout)
            child_pids.update(report[k] for k in ['brokerPID', 'scriptPID', 'restartedScriptPID'])
            print(f"通过：原生 {report['nativeCount']} 个、脚本 {report['scriptCount']} 个声音；{len(report['tests'])} 项 PCM/取消/错误测试通过。", flush=True)
            resolutions = []
            for test in report['tests']:
                if test['label'].startswith('script-'):
                    resolution = run(executable, '--resolve-voice', test['voice'], capture_output=True, text=True, timeout=15)
                    resolutions.append(json.loads(resolution.stdout))
            (work / 'sandbox-resolve.json').write_text(json.dumps(resolutions, ensure_ascii=False, indent=2))
            print('沙盒原生创建对照：' + json.dumps(resolutions, ensure_ascii=False), flush=True)
        if args.appex or args.only_appex:
            host, extension = build_extension(work, entitlements)
            run(LSREGISTER, '-f', host)
            run('/usr/bin/pluginkit', '-a', extension)
            time.sleep(2)
            listing = run('/usr/bin/pluginkit', '-m', '-A', '-D', '-v', '-i', 'com.yxycode17.voassist.probehost.voice', capture_output=True, text=True)
            (work / 'appex-registration.txt').write_text(listing.stdout)
            print(listing.stdout, flush=True)
            try:
                run('/usr/bin/open', '-W', '-n', '--stdout', work / 'appex-result.json', '--stderr', work / 'appex-error.txt', host, timeout=110)
                output = (work / 'appex-result.json').read_text()
                if not output.strip():
                    raise RuntimeError((work / 'appex-error.txt').read_text())
            except subprocess.CalledProcessError as error:
                (work / 'appex-error.txt').write_text(error.stderr or '')
                print(error.stderr, flush=True)
                raise
            extension_report = json.loads(output)
            child_pids.add(extension_report['extensionPID'])
            print(json.dumps(extension_report, ensure_ascii=False, indent=2), flush=True)
        run('/bin/launchctl', 'kickstart', '-k', f'{DOMAIN}/{NAME}')
        restarted = run(executable, '--catalogue-only', capture_output=True, text=True, timeout=45)
        (work / 'restart.json').write_text(restarted.stdout)
        restarted_report = json.loads(restarted.stdout)
        if not restarted_report['ok']:
            raise RuntimeError('服务重启后枚举失败')
        child_pids.add(restarted_report['brokerPID'])
        print('服务重启后，沙盒客户端重新连接并枚举成功', flush=True)
    finally:
        cleanup_errors = []
        # 记录本轮进程树，避免遗漏异常退出前尚未写入报告的 Swift 子进程。
        snapshot = subprocess.run(['/bin/ps', '-axo', 'pid=,ppid=,command='], capture_output=True, text=True)
        processes = []
        for line in snapshot.stdout.splitlines():
            fields = line.strip().split(None, 2)
            if len(fields) == 3:
                pid, parent, command = int(fields[0]), int(fields[1]), fields[2]
                processes.append((pid, parent, command))
                if str(work) in command or str(work.resolve()) in command:
                    child_pids.add(pid)
        for _ in range(4):
            child_pids.update(pid for pid, parent, _ in processes if parent in child_pids)
        def cleanup_command(*command):
            result = subprocess.run(list(map(str, command)), capture_output=True, text=True)
            if result.returncode != 0:
                cleanup_errors.append(result.stderr or ' '.join(map(str, command)))
        if extension is not None:
            cleanup_command('/usr/bin/pluginkit', '-r', extension)
            if host:
                cleanup_command(LSREGISTER, '-u', host)
        if registered:
            cleanup_command('/bin/launchctl', 'bootout', f'{DOMAIN}/{NAME}')
            for _ in range(100):
                state = subprocess.run(['/bin/launchctl', 'print', f'{DOMAIN}/{NAME}'], capture_output=True)
                if state.returncode != 0:
                    break
                time.sleep(0.1)
            else:
                cleanup_errors.append('测试服务仍已注册')
        time.sleep(1)
        terminated = []
        for pid in child_pids:
            # PID 已重用时不发送信号；仅处理本轮快照中相同命令的进程。
            info = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'command='], capture_output=True, text=True)
            original = next((cmd for old, _, cmd in processes if old == pid), None)
            if info.returncode == 0 and original == info.stdout.strip():
                try:
                    os.kill(pid, signal.SIGTERM)
                    terminated.append(pid)
                except ProcessLookupError:
                    pass
        time.sleep(0.3)
        remaining = []
        for pid in terminated:
            info = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'command='], capture_output=True, text=True)
            original = next((cmd for old, _, cmd in processes if old == pid), None)
            if info.returncode == 0 and info.stdout.strip() == original:
                remaining.append(pid)
        if remaining:
            cleanup_errors.append(f'测试进程尚未退出：{remaining}')
        # 删除测试包，防止 Launch Services 后续重新发现扩展；保留测量结果。
        for bundle in [app, host]:
            if bundle and bundle.exists():
                shutil.rmtree(bundle)
        cleanup = {'ok': not cleanup_errors, 'serviceUnregistered': registered and not any('仍已注册' in e for e in cleanup_errors),
                   'extensionUnregistered': extension is not None and not cleanup_errors,
                   'terminatedPIDs': terminated, 'errors': cleanup_errors}
        (work / 'cleanup.json').write_text(json.dumps(cleanup, ensure_ascii=False, indent=2))
        print(f'清理结果：{json.dumps(cleanup, ensure_ascii=False)}', flush=True)
        print(f'测试输出保留于 {work}', flush=True)
        if cleanup_errors:
            raise RuntimeError('；'.join(cleanup_errors))



if __name__ == '__main__':
    main()
