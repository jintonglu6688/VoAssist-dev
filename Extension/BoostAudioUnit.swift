import AVFoundation
import AudioToolbox
import os

private let log = Logger(subsystem: "com.zdyi.voassist", category: "voice")

/// Each call the system makes into the extension, its thread and how long it took: into the diagnostic log while the
/// user records one (and, in a development build, the device log as `VOASSIST-CALL`), to see what the host waits for
/// (around locking and waking the phone, say).
private func traced<T>(_ what: String, _ body: () throws -> T) rethrows -> T {
    let t0 = Date()
    defer {
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        let thread = Thread.isMainThread ? "main" : "bg"
        #if DEBUG
        log.notice("VOASSIST-CALL \(what, privacy: .public) on \(thread, privacy: .public): \(ms) ms")
        #endif
        DiagnosticLog.write("call \(what) on \(thread): \(ms) ms")
    }
    return try body()
}

public class BoostAudioUnit: AVSpeechSynthesisProviderAudioUnit {
    /// Before iOS 27 VoiceOver works another way (logs from iOS 26.7 phones and an iPad): it sends each part of an item as
    /// a request of its own, after a cancel, and went on to no second part with this extension ("点赞" without its count,
    /// "可按住 转文字" without "文本栏", no hint), while Apple's voices and eSpeak-NG-style providers read them all: the
    /// system synthesizer announced every utterance to VoiceOver, which then dropped the rest (`AnnouncementGuard`).
    /// There a pull with nothing to play and nothing coming also says "complete" with no frames, as eSpeak-NG's provider
    /// does (`AudioRing.completeWhenIdle`), and a pull waits a little for a late block rather than leave a gap (the host
    /// may pull ahead of real time).
    #if os(iOS)
    static let beforeIOS27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27
    #else
    static let beforeIOS27 = false
    #endif

    private var outputBus: AUAudioUnitBus
    private var _outputBusses: AUAudioUnitBusArray!
    private let ring: AudioRing
    #if os(macOS)
    private let worker: MacSpeechClient
    #else
    private let worker = SynthWorker(plainText: BoostAudioUnit.beforeIOS27)
    #endif
    /// Set by the app's `sendLog` command: the next read of the state carries the diagnostic log.
    private var sendLog = false

    @objc override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let ring = AudioRing()
        self.ring = ring
        #if os(macOS)
        worker = MacSpeechClient(ring: ring)
        #endif
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(SystemVoice.sampleRate), channels: 1, interleaved: false)!
        outputBus = try AUAudioUnitBus(format: format)
        try super.init(componentDescription: componentDescription, options: options)
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        ring.completeWhenIdle = BoostAudioUnit.beforeIOS27
        #if os(iOS)
        if BoostAudioUnit.beforeIOS27 && !ProcessInfo.processInfo.isiOSAppOnMac { _ = AnnouncementGuard.install() }
        #endif
        // maximumFramesToRender is left to the host (a limit of its own can make render calls fail while music plays).
        // The synthesizer is not touched here: the system also creates this unit just to list voices.
        #if os(iOS)
        worker.start()
        #endif
        traced("init") {}
    }

    deinit {
        traced("deinit") {
            #if os(macOS)
            ring.reset()
            #endif
            worker.stop()
        }
    }

    public override var outputBusses: AUAudioUnitBusArray { _outputBusses }

    /// The user's voice schemes (the app's `schemes.json`; the default schemes before the app first ran).
    private var schemes: [VoiceScheme] { VoiceScheme.shared() }

    /// Only the schemes, each in its main voice's language list (`offeredLanguages`: a Chinese one in every Chinese list,
    /// as a voice per list), not also in its secondary voice's (a Chinese scheme reads English through its secondary
    /// voice all the same).
    public override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get {
            traced("speechVoices") {
                schemes.flatMap { s in
                    s.offeredLanguages.map {
                        AVSpeechSynthesisProviderVoice(name: s.name, identifier: s.providerIdentifier(for: $0),
                                                       primaryLanguages: [$0], supportedLanguages: [$0])
                    }
                }
            }
        }
        set {}
    }

    /// The voices this extension can use, for the app (`UsableVoices`): an out-of-process audio unit's state is the one
    /// thing it can hand over.
    public override var fullState: [String: Any]? {
        get {
            traced("fullState get") {
                var s = super.fullState ?? [:]
                s[UsableVoices.stateKey] = AVSpeechSynthesisVoice.speechVoices()
                    .filter { VoiceEntry.isWrappable($0.identifier) }
                    .map { ["id": $0.identifier, "name": $0.name, "lang": $0.language] }
                if sendLog {
                    sendLog = false
                    s[DiagnosticLog.logKey] = DiagnosticLog.contents()
                }
                return s
            }
        }
        set {
            traced("fullState set") {
                // the app's commands about the diagnostic log (see `DiagnosticLog`)
                switch newValue?[DiagnosticLog.commandKey] as? String {
                case "sendLog": sendLog = true
                case "clearLog": DiagnosticLog.clear()
                #if DEBUG && os(iOS)
                case "cpuBench": CPUBench.run()
                case "rateBench": CPUBench.rates()
                case "mixBench": CPUBench.mixed()
                case "cacheBench": CPUBench.cached()
                case "placeBench": CPUBench.placement()
                case "bgBench": CPUBench.background()
                case "splitBench": CPUBench.split()
                case "usage": CPUBench.usage()
                #endif
                default: super.fullState = newValue
                }
            }
        }
    }

    public override func allocateRenderResources() throws {
        try traced("allocateRenderResources") { try allocate() }
    }

    public override func deallocateRenderResources() {
        traced("deallocateRenderResources") {
            #if os(macOS)
            worker.cancel(generation: ring.reset())
            #endif
            super.deallocateRenderResources()
        }
    }

    private func allocate() throws {
        try super.allocateRenderResources()
        #if DEBUG
        // which system voices this process can see (the app may see more)
        let seen = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") || $0.language.hasPrefix("yue") || $0.language.hasPrefix("en") }
        log.notice("VOASSIST-VOICES \(seen.count) zh/en voices: \(seen.map { "\($0.identifier)[\($0.quality.rawValue)]" }.joined(separator: " "), privacy: .public)")
        #endif
        // a guess at the scheme VoiceOver uses (the first one) and its secondary voice; the worker loads the right ones
        // after the first request in any case
        guard let first = schemes.first else { return }
        #if os(macOS)
        worker.warm(first.id)
        #else
        worker.warm(first.main, secondary: first.secondary)
        #endif
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let ring = self.ring
        let legacy = BoostAudioUnit.beforeIOS27
        return { actionFlags, _, frameCount, _, outputData, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            let frames = Int(frameCount)
            var delivered = frames
            for i in 0..<abl.count {
                guard let dst = abl[i].mData?.assumingMemoryBound(to: Float.self) else { continue }
                if i == 0 {
                    // possibly a real-time thread: no real waiting (the synthesis runs ~150x faster than real time and the
                    // first audio is awaited in synthesizeSpeechRequest), only a few ms of slack for a late block
                    // (before iOS 27 more of it: a host pulling ahead of real time had better get a late block than a gap)
                    let (n, finished) = ring.read(into: dst, count: frames, timeout: legacy ? 0.02 : 0.003)
                    #if LATENCY_PROBE
                    if let line = LatencyTrace.sound(dst, n) {
                        DispatchQueue.global().async { log.notice("LATENCY-TRACE frames \(frames) | \(line, privacy: .public)") }
                    }
                    #endif
                    if n < frames { (dst + n).update(repeating: 0, count: frames - n) }
                    if finished {
                        actionFlags.pointee = .offlineUnitRenderAction_Complete
                        delivered = n // the last block reports the frames it really holds (none when idle)
                    }
                } else {
                    dst.update(repeating: 0, count: frames)
                }
                abl[i].mDataByteSize = UInt32(delivered * MemoryLayout<Float>.size)
            }
            return noErr
        }
    }

    public override func synthesizeSpeechRequest(_ speechRequest: AVSpeechSynthesisProviderRequest) {
        traced("synthesizeSpeechRequest") { synthesize(speechRequest) }
    }

    private func synthesize(_ speechRequest: AVSpeechSynthesisProviderRequest) {
        #if LATENCY_PROBE
        LatencyTrace.begin(Thread.isMainThread ? "request(main)" : "request(bg)")
        #endif
        let gen = ring.reset(producing: true) // also tells a still-running previous utterance to stop
        recordPreviousPlayback()
        #if os(macOS)
        worker.submit(speechRequest.ssmlRepresentation, scheme: scheme(for: speechRequest.voice), generation: gen)
        #else
        worker.submit(SynthWorker.Job(ssml: speechRequest.ssmlRepresentation, scheme: scheme(for: speechRequest.voice), gen: gen, ring: ring,
                                      voice: "\(speechRequest.voice.identifier) \(speechRequest.voice.primaryLanguages)/\(speechRequest.voice.supportedLanguages)"))
        #endif
        // Return once the first audio exists: the host starts pulling when this returns, and every block pulled before
        // that would be silence in front of the speech. The synthesizer reports on the main queue, so when the system
        // calls us on the main thread, its run loop has to keep turning while we wait.
        // Start with a little audio in hand (or the whole of a shorter utterance), so that the first blocks do not run dry
        // while the speed-up is still catching up; more during a voice switch (AudioRing).
        // Not longer: the host's calls come one after another, so while this waits, its cancel and the next request
        // wait too. (Builds 21-26 waited for the whole request before iOS 27: an iPad with iPadOS 26.7 got a long item
        // after 520 ms instead of 24, and swiping on meanwhile waited for all of it; it never ran dry without the wait.)
        let deadline = Date(timeIntervalSinceNow: 0.8)
        if Thread.isMainThread {
            while !ring.ready(gen: gen) && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
            }
        } else {
            ring.waitForAudio(gen: gen, timeout: deadline.timeIntervalSinceNow)
        }
        #if LATENCY_PROBE
        LatencyTrace.mark("ready")
        #endif
    }

    /// The scheme behind the voice VoiceOver asked for. A scheme deleted meanwhile is read by another one of its language
    /// (or the plain default), so VoiceOver never goes silent.
    private func scheme(for voice: AVSpeechSynthesisProviderVoice) -> VoiceScheme {
        let list = schemes
        if let id = VoiceScheme.schemeID(fromProvider: voice.identifier), let s = list.first(where: { $0.id == id }) { return s }
        let lang = voice.primaryLanguages.first ?? "zh-CN"
        if let s = list.first(where: { $0.language == lang }) { return s }
        return VoiceScheme.defaults.first { $0.language == lang }
            ?? VoiceScheme(name: voice.name, main: VoiceEntry(id: "", name: voice.name, lang: lang), secondary: nil)
    }

    public override func cancelSpeechRequest() {
        traced("cancelSpeechRequest") {
            #if os(macOS)
            worker.cancel(generation: ring.reset())
            #else
            ring.reset()
            #endif
            recordPreviousPlayback()
        }
    }

    /// How the host played the request before (over once the next one comes, or it is cancelled), for the diagnostic log.
    private func recordPreviousPlayback() {
        guard DiagnosticLog.isOn, let p = ring.previousPlayback(), p.gen > 0, p.pulls > 0 || p.samples > 0 else { return }
        DiagnosticLog.write("playback #\(p.gen): first pull after \(p.firstPullAfterMs.map { "\($0) ms" } ?? "never"), \(p.pulls) pulls of \(p.minFrames)-\(p.maxFrames) frames (\(p.pullsBeforeAudio) before any audio), first audio out after \(p.startedAfterMs.map { "\($0) ms" } ?? "never"), ran dry \(p.ranDry) times (\(p.dryMs) ms), \(p.samples) samples, \(p.complete ? "complete" : "not complete")")
    }
}

/// Entry point named in the extension's Info.plist (NSExtensionPrincipalClass).
@objc(BoostAudioUnitFactory)
public class BoostAudioUnitFactory: NSObject, AUAudioUnitFactory {
    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        try BoostAudioUnit(componentDescription: componentDescription, options: [])
    }

    // AUAudioUnitFactory inherits NSExtensionRequestHandling; there is nothing to do per request.
    public func beginRequest(with context: NSExtensionContext) {}
}
