#!/usr/bin/env python3
"""模拟 launchd 的相对 argv[0] 与根工作目录，验证正式服务的资源路径解析。"""
import json
from pathlib import Path
import subprocess
import tempfile

source = Path(__file__).resolve().parents[1] / 'Mac/SpeechService/ServicePaths.swift'
with tempfile.TemporaryDirectory(prefix='voassist-paths-') as directory:
    root = Path(directory).resolve()
    app = root / '测试助手.app'
    relative = 'Contents/Library/VoAssistSpeech/VoAssistSpeechService'
    executable = app / relative
    executable.parent.mkdir(parents=True)
    main = root / 'main.swift'
    main.write_text('''import Foundation
let value = ["executable": ServicePaths.executableURL?.path ?? "",
             "app": ServicePaths.appURL?.path ?? "",
             "argv0": CommandLine.arguments[0]]
FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: value))
''')
    subprocess.run(['swiftc', str(source), str(main), '-o', str(executable)], check=True)
    for argv0 in [relative, str(executable)]:
        result = subprocess.run([argv0], executable=str(executable), cwd='/',
                                capture_output=True, text=True, check=True)
        value = json.loads(result.stdout)
        assert value['argv0'] == argv0, value
        assert Path(value['executable']).resolve() == executable.resolve(), value
        assert Path(value['app']).resolve() == app.resolve(), value
    print('通过：相对/绝对 argv[0]、根工作目录、中文 App 路径均正确解析。')
