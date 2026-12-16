#!/usr/bin/python3
"""在目标 Mac 上对照原生、Swift 解释器和助手随包脚本，不注册或停止服务。"""
import argparse
import array
import json
import os
from pathlib import Path
import plistlib
import queue
import re
import subprocess
import tempfile
import threading

PROBE = r'''
import AVFoundation
import Foundation
let rows = AVSpeechSynthesisVoice.speechVoices().map {
    ["id": $0.identifier, "name": $0.name, "lang": $0.language]
}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: rows))
'''


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise RuntimeError(result.stderr.strip()[:800] or '退出码 %d' % result.returncode)
    return result.stdout.strip()


def catalog(rows):
    # 与 VoiceEntry.isWrappable 一致。不输出第三方声音、方案或用户输入。
    return {row['id']: row for row in rows if row['id'].startswith('com.apple.')
            and '.speech.synthesis.voice.' not in row['id']}


def bundled(script, voice):
    if not script.is_file():
        raise RuntimeError('未找到随包脚本，请核对 --app 指定的 App 路径')
    events = queue.Queue()
    with tempfile.TemporaryFile() as errors:
        child = subprocess.Popen(['/usr/bin/swift', str(script)], cwd='/', stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=errors)

        def read():
            def exact(n):
                data = child.stdout.read(n)
                if len(data) != n:
                    raise EOFError('随包脚本提前退出')
                return data
            try:
                while True:
                    size = int.from_bytes(exact(4), 'big')
                    if not 0 < size <= 1024 * 1024:
                        raise ValueError('无效的脚本响应长度')
                    meta = json.loads(exact(size))
                    if not 0 <= meta['bytes'] <= 4 * 1024 * 1024:
                        raise ValueError('无效的音频长度')
                    events.put((meta, exact(meta['bytes'])))
            except Exception as error:
                events.put(error)

        def send(**command):
            child.stdin.write((json.dumps(command) + '\n').encode())
            child.stdin.flush()

        def receive(token):
            try:
                event = events.get(timeout=35)
            except queue.Empty:
                raise RuntimeError('等待随包脚本响应超过 35 秒')
            if isinstance(event, Exception):
                raise event
            meta, data = event
            if meta.get('id') != token or meta.get('type') == 'error':
                raise RuntimeError(meta.get('error', '响应编号不匹配'))
            return meta, data

        reader = threading.Thread(target=read, daemon=True)
        reader.start()
        try:
            send(id='list', op='list', refresh=True)
            meta, _ = receive('list')
            result = catalog(meta['voices'])
            if voice:
                try:
                    # 允许用已知标识单独测试“未列出但可创建”的情形。
                    send(id='test', op='speak', voice=voice, instance='test', text='测试 Test')
                    count = 0
                    while True:
                        meta, pcm = receive('test')
                        count += sum(abs(x) > 0.00001 for x in array.array('f', pcm))
                        if meta['type'] == 'done':
                            print('指定声音非静音采样数', count)
                            break
                        if meta['type'] not in ('pcm', 'segment'):
                            raise RuntimeError(meta['type'])
                except Exception as error:
                    print('指定声音合成失败', error)
            return result
        except Exception as error:
            errors.seek(0)
            detail = errors.read(1500).decode(errors='replace').strip()
            raise RuntimeError('%s %s' % (error, detail)) from error
        finally:
            child.stdin.close()
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
            reader.join(timeout=2)
            child.stdout.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path('/Applications/旁白助手.app'))
    parser.add_argument('--voice', help='可选，使用精确 Apple identifier 验证是否返回音频')
    args = parser.parse_args()
    if args.voice and (not args.voice.startswith('com.apple.') or '.speech.synthesis.voice.' in args.voice):
        parser.error('仅支持助手允许的 Apple 声音标识')
    contents = args.app.resolve() / 'Contents'
    print('macOS', run('/usr/bin/sw_vers', '-productVersion'), os.uname().machine)
    if (contents / 'Info.plist').exists():
        info = plistlib.loads((contents / 'Info.plist').read_bytes())
        print('助手', info.get('CFBundleShortVersionString'), '构建', info.get('CFBundleVersion'))
    try:
        print(run('/usr/bin/swift', '--version').splitlines()[0])
    except Exception as error:
        print('Swift 工具链不可用，请先检查 Xcode Command Line Tools。', error)
        return 1
    results = {}
    with tempfile.TemporaryDirectory() as work:
        source = Path(work) / 'main.swift'
        source.write_text(PROBE)
        binary = Path(work) / 'native'

        def native():
            run('/usr/bin/swiftc', source, '-o', binary)
            return catalog(json.loads(run(binary)))

        for name, probe in [
            ('编译程序', native),
            ('最小脚本', lambda: catalog(json.loads(run('/usr/bin/swift', source)))),
            ('随包脚本', lambda: bundled(contents / 'Library/VoAssistSpeech/TTSService.swift', args.voice))
        ]:
            try:
                voices = results[name] = probe()
                print(name, '过滤后 Apple 声音数', len(voices))
                if args.voice:
                    print('  指定标识', '已列出' if args.voice in voices else '未列出')
            except Exception as error:
                print(name, '失败', str(error).replace(str(Path.home()), '~').replace(work, '<临时目录>'))
    if len(results) < 3:
        return 1
    native, minimal, service = results.values()
    print('随包脚本比编译程序多出的声音数', len(service.keys() - native.keys()))
    print('最小脚本有、随包脚本没有的声音数', len(minimal.keys() - service.keys()))
    print('以下列出枚举差异及标识含 gryphon 或 siri 的条目。标识仅供排查，不据此断定声音类型。')
    for key in sorted(native.keys() | minimal.keys() | service.keys()):
        sources = [name for name, voices in results.items() if key in voices]
        if len(sources) < 3 or re.search('gryphon|siri', key, re.I):
            row = service.get(key) or minimal.get(key) or native[key]
            print(row['lang'], row['name'], key, '、'.join(sources))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
