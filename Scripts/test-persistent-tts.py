#!/usr/bin/env python3
"""验证正式 Swift 脚本常驻、多实例隔离和 EOF 清理；不安装或注册任何服务。"""
import array
import argparse
import json
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import uuid


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--voice', default='com.apple.ttsbundle.gryphon-neural_Li-Mu_zh-CN_premium',
                        help='精确声音 identifier，默认使用此前探针确认的中文差集声音')
    args = parser.parse_args()
    script = Path(__file__).resolve().parents[1] / 'Mac/SpeechService/Resources/TTSService.swift'
    events = queue.Queue()
    with tempfile.TemporaryFile() as errors:
        process = subprocess.Popen(['/usr/bin/swift', str(script)], stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=errors)
        pid = process.pid

        def read_frames():
            def exact(size):
                data = bytearray()
                while len(data) < size:
                    chunk = process.stdout.read(size - len(data))
                    if not chunk:
                        raise EOFError('语音脚本提前退出')
                    data.extend(chunk)
                return data
            try:
                while True:
                    size = int.from_bytes(exact(4), 'big')
                    assert 0 < size <= 1024 * 1024
                    meta = json.loads(exact(size))
                    assert 0 <= meta['bytes'] <= 4 * 1024 * 1024
                    events.put((meta, exact(meta['bytes'])))
            except BaseException as error:
                events.put(error)

        threading.Thread(target=read_frames, daemon=True).start()

        def send(op, **fields):
            token = fields.pop('id', str(uuid.uuid4()))
            process.stdin.write((json.dumps(dict(op=op, id=token, **fields)) + '\n').encode())
            process.stdin.flush()
            return token

        def receive():
            event = events.get(timeout=40)
            if isinstance(event, BaseException):
                raise event
            assert process.pid == pid and process.poll() is None
            return event

        def collect(ids):
            pending, totals = set(ids), dict.fromkeys(ids, 0)
            while pending:
                meta, pcm = receive()
                token = meta['id']
                if token not in pending:
                    continue
                assert meta['type'] != 'error', meta
                if pcm:
                    samples = array.array('f', pcm)
                    totals[token] += sum(abs(sample) > 0.00001 for sample in samples)
                if meta['type'] in ('done', 'cancelled'):
                    assert meta['type'] == 'done', meta
                    assert totals[token] > 0, meta
                    pending.remove(token)
            return totals

        try:
            token = send('list')
            meta, _ = receive()
            assert meta['id'] == token and meta['type'] == 'voices', meta
            # 这是脚本生命周期测试；差集路由另由架构探针和后端测试验证。
            voices = meta['voices']
            voice = next((v for v in voices if v['id'] == args.voice), None)
            assert voice is not None, '指定声音未安装，请通过 --voice 指定本机已验证的声音 identifier'
            options = dict(voice=voice['id'], rate=0.5, pitch=1)
            results = []
            for index in range(3):
                token = send('speak', instance='sequential', text='连续朗读测试。', **options)
                results.append(collect([token]))
            long = send('speak', instance='cancelled', text='这是一段用于取消的测试文本。' * 200, **options)
            while True:
                meta, pcm = receive()
                if meta['id'] == long and pcm:
                    break
            send('cancel', id=long)
            first = send('speak', instance='cancelled', text='打断后继续朗读。', **options)
            second = send('speak', instance='independent', text='另一个实例正常朗读。', **options)
            results.append(collect([first, second]))
            send('release', instance='cancelled')
            token = send('speak', instance='independent', text='释放其他实例后继续朗读。', **options)
            results.append(collect([token]))
            process.stdin.close()
            assert process.wait(timeout=10) == 0
            print(json.dumps(dict(pid=pid, voice=voice['id'], voiceCount=len(voices),
                                  successfulRequests=6, nonzeroSamples=results, eofExit=True), ensure_ascii=False, indent=2))
        finally:
            if process.poll() is None:
                process.stdin.close()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            process.stdout.close()


if __name__ == '__main__':
    main()
