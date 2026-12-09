import AVFoundation
import os

private let log = Logger(subsystem: "com.zdyi.voassist", category: "voice")

/// One persistent synthesis thread. `AVSpeechSynthesizer.write` reports on the main queue, so the waiting happens here,
/// never on the main thread. Only the newest request matters.
final class SynthWorker {
    struct Job {
        let ssml: String
        let scheme: VoiceScheme
        let gen: Int
        let ring: AudioRing
        var submitted = Date()
        /// The voice VoiceOver asked for (for the diagnostic log).
        var voice = ""
    }

    private let cond = NSCondition()
    private var pending: Job?
    /// The scheme in use: its voices are loaded while idle, in every synthesizer that may read them.
    private var warmScheme: (main: VoiceEntry, secondary: VoiceEntry?, third: VoiceEntry?)?
    private var gaveUp = Set<String>() // warm-ups that failed for another reason than a request (worker thread only)
    private var stopping = false
    /// The synthesizers for the main voice and for the secondary one (`BoostSynthesis.runPieces`, `runPerVoice`), the
    /// one in use first (worker thread only), all loaded while idle. One whose utterance was cut short goes on
    /// working for a while (its didCancel came 260-345 ms after the stop on an iPad with iPadOS 26.7, for a long item),
    /// and a new utterance on it waits for that: the next item sounded after 211-322 ms there, 11-20 ms on an idle one.
    /// Fast swiping cuts nearly every item short, so a request goes to an idle one. A synthesizer made on the spot is no
    /// help: loading it took as long (231-288 ms). Each loaded one costs ~4 MB.
    private var mains = [SystemVoice(), SystemVoice(), SystemVoice()]
    #if os(macOS)
    private var thirds = [SystemVoice(), SystemVoice()]
    #else
    private var thirds: [SystemVoice] = []
    #endif
    private var thirdVoice: SystemVoice { thirds.first ?? otherVoice }
    private var others = [SystemVoice(), SystemVoice()]
    private var voice: SystemVoice { mains[0] }
    private var otherVoice: SystemVoice { others[0] }
    private let all: [SystemVoice] // for `wake` from the host's threads
    /// Before iOS 27 VoiceOver's requests are read as plain text (`BoostSynthesis.runPerVoice`), from then on as SSML.
    private let plainText: Bool

    init(plainText: Bool) {
        self.plainText = plainText
        all = mains + others + thirds
    }

    func start() {
        let t = Thread { [self] in self.loop() }
        t.name = "voassist-synth"
        t.qualityOfService = .userInitiated
        t.start()
    }

    func stop() {
        cond.lock(); stopping = true; cond.signal(); cond.unlock()
    }

    func submit(_ job: Job) {
        cond.lock(); pending = job; cond.signal(); cond.unlock()
        for s in all { s.wake() } // the request being read notices at once that it was cut short
    }

    /// Puts an idle synthesizer first, one with `voice` loaded if there is one; with none idle, the one cut short first
    /// (the first to be done).
    private func idleFirst(_ pool: inout [SystemVoice], for voice: VoiceEntry?) {
        guard !pool.isEmpty, pool[0].isBusy else { return }
        let idle = pool.indices.filter { !pool[$0].isBusy }
        func loaded(_ i: Int) -> Bool {
            voice.flatMap { pool[i].resolve($0) }.map { pool[i].loadedVoices.contains($0.identifier) } ?? false
        }
        let pick = idle.first(where: loaded) ?? idle.first
            ?? pool.indices.min { (pool[$0].stoppedAt ?? .distantPast) < (pool[$1].stoppedAt ?? .distantPast) } ?? 0
        pool.insert(pool.remove(at: pick), at: 0)
    }

    /// Loads a scheme's voices in the background (a voice's first utterance is ~250 ms slower).
    func warm(_ main: VoiceEntry, secondary: VoiceEntry?, third: VoiceEntry? = nil) {
        cond.lock(); warmScheme = (main, secondary, third); cond.signal(); cond.unlock()
    }

    /// A request is waiting: a warm-up gives way to it.
    private var requestWaiting: Bool {
        cond.lock(); defer { cond.unlock() }
        return pending != nil || stopping
    }

    private func loop() {
        while true {
            cond.lock()
            while pending == nil && warmScheme == nil && !stopping { cond.wait() }
            if stopping { cond.unlock(); break }
            let job = pending
            pending = nil
            let scheme = job == nil ? warmScheme : nil
            cond.unlock()
            if let job = job {
                run(job)
                // VoiceOver may use any of our schemes: the one in use is loaded everywhere while idle
                cond.lock(); warmScheme = (job.scheme.main, job.scheme.secondary, job.scheme.third); cond.unlock()
            } else if let w = scheme {
                // one voice in one synthesizer at a time, so a request never waits for more than one warm-up
                if let next = nextWarmUp(main: w.main, secondary: w.secondary, third: w.third) {
                    if !next.run() && !requestWaiting { gaveUp.insert(next.key) }
                } else {
                    cond.lock()
                    if let c = warmScheme, c.main == w.main, c.secondary == w.secondary, c.third == w.third { warmScheme = nil }
                    cond.unlock()
                }
            }
        }
    }

    private struct WarmUp {
        let key: String
        let run: () -> Bool
    }

    /// The next voice to load: the main voice, then the secondary one, in the synthesizers in use, then in the others.
    private func nextWarmUp(main: VoiceEntry, secondary: VoiceEntry?, third: VoiceEntry?) -> WarmUp? {
        var list: [(SystemVoice, VoiceEntry, VoiceEntry?)] = []
        for i in 0..<max(mains.count, others.count) {
            if i < mains.count { list.append((mains[i], main, nil)) }
            if let o = secondary, i < others.count { list.append((others[i], o, nil)) }
            if let t = third, i < thirds.count { list.append((thirds[i], t, nil)) }
        }
        for (s, entry, within) in list where !s.isBusy {
            guard let id = s.resolve(entry)?.identifier, !s.loadedVoices.contains(id) else { continue }
            let key = "\(ObjectIdentifier(s).hashValue) \(id)"
            if gaveUp.contains(key) { continue }
            let n = (mains.firstIndex { $0 === s }).map { "main \($0)" } ?? (others.firstIndex { $0 === s }).map { "other \($0)" } ?? "?"
            return WarmUp(key: key) {
                let t0 = Date()
                let ok = s.warmUp(entry, within: within, isCancelled: { self.requestWaiting })
                DiagnosticLog.write("warm-up of \(id) in synthesizer \(n): \(ok ? "done" : "gave way") in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                return ok
            }
        }
        return nil
    }

    private func run(_ job: Job) {
        let ring = job.ring, gen = job.gen
        guard ring.generation == gen else { return } // superseded before it started
        idleFirst(&mains, for: job.scheme.main)
        idleFirst(&others, for: job.scheme.secondary)
        idleFirst(&thirds, for: job.scheme.third)
        let t0 = Date()
        #if LATENCY_PROBE
        LatencyTrace.mark("worker")
        #endif
        #if DEBUG
        // what VoiceOver sends, for `sudo log collect --device-udid <phone>` (the extension cannot write into the group)
        #if os(iOS)
        log.notice("VOASSIST-SSML \(job.scheme.name, privacy: .public) | \(String(job.ssml.prefix(400)), privacy: .public)")
        #endif
        // the voice the scheme asks for, and the one the extension really gets
        log.notice("VOASSIST-VOICE \(job.scheme.name, privacy: .public): main \(job.scheme.main.id, privacy: .public) -> \(self.voice.resolve(job.scheme.main)?.identifier ?? "nil", privacy: .public); secondary \(job.scheme.secondary?.id ?? "-", privacy: .public) -> \(job.scheme.secondary.flatMap { self.otherVoice.resolve($0)?.identifier } ?? "-", privacy: .public); third \(job.scheme.third?.id ?? "-", privacy: .public) -> \(job.scheme.third.flatMap { self.thirdVoice.resolve($0)?.identifier } ?? "-", privacy: .public)")
        #endif
        let settings = BoostSettings.shared()
        #if LATENCY_PROBE
        LatencyTrace.mark("settings")
        #endif
        var firstAudio: Date?
        let out: ([Float]) -> Void = { pcm in
            #if LATENCY_PROBE
            if !pcm.isEmpty { LatencyTrace.mark("first output") }
            #endif
            if firstAudio == nil && !pcm.isEmpty { firstAudio = Date() }
            ring.append(pcm, gen: gen)
        }
        // a piece at a time as it is played (`BoostSynthesis.paceBelow`)
        var waits = 0
        let pace: ((TimeInterval) -> Void)? = settings.allAtOnce ? nil : { if ring.waitUntilLow(gen: gen, $0) { waits += 1 } }
        let status = plainText
            ? BoostSynthesis.runPerVoice(ssml: job.ssml, scheme: job.scheme, settings: settings, rules: RuleBook.shared(),
                                         main: voice, other: otherVoice, third: thirdVoice, cache: SoundCache.shared, pace: pace,
                                         isCancelled: { ring.generation != gen }, emit: out)
            : BoostSynthesis.runPieces(ssml: job.ssml, scheme: job.scheme, settings: settings, rules: RuleBook.shared(),
                                       main: voice, other: otherVoice, third: thirdVoice, cache: SoundCache.shared, pace: pace,
                                       isCancelled: { ring.generation != gen }, emit: out)
        if status != .ok && status != .cancelled {
            log.error("request failed: \(String(describing: status), privacy: .public) voice \(job.scheme.main.id, privacy: .public)")
        }
        log.debug("request done in \(Int(Date().timeIntervalSince(t0) * 1000)) ms: \(String(describing: status), privacy: .public), end: \(self.voice.lastEnd, privacy: .public)")
        if DiagnosticLog.isOn {
            record(job, status: status, started: t0, firstAudio: firstAudio, waits: pace == nil ? nil : waits)
        }
        ring.finish(gen: gen)
    }

    /// One request in the diagnostic log: the scheme and the voices it really got, VoiceOver's rate, what was read (or
    /// only its length), and how long each step took.
    private func record(_ job: Job, status: BoostSynthesis.Status, started t0: Date, firstAudio: Date?, waits: Int?) {
        func ms(_ a: Date, _ b: Date) -> Int { Int(b.timeIntervalSince(a) * 1000) }
        func voices(_ e: VoiceEntry?, synth: SystemVoice) -> String { e.map { "\($0.id) -> \(synth.resolve($0)?.identifier ?? "none")" } ?? "none" }
        let s = job.scheme
        let request = SSML.parse(job.ssml)
        // VoiceOver's own SSML, when what it reads may be recorded: how it marks up a request (bookmarks, languages ...)
        if DiagnosticLog.recordsSpeech { DiagnosticLog.write("request #\(job.gen) ssml: \(job.ssml.prefix(800))") }
        DiagnosticLog.write("request #\(job.gen) for \(job.voice)")
        DiagnosticLog.write("request #\(job.gen) \"\(s.name)\": main \(voices(s.main, synth: voice)), secondary \(voices(s.secondary, synth: otherVoice)), third \(voices(s.third, synth: thirdVoice)); VoiceOver rate \(Int((request.rate * 100).rounded()))%, boost \(s.boost), numbers \(s.numbers.rawValue), rules \(s.useRules ? "on" : "off"); \(DiagnosticLog.speech(request.segments.map(\.text).joined(separator: " ")))")
        let cache = SoundCache.shared.counts
        let how = (plainText ? "plain text" : "SSML pieces") + ", a synthesizer per voice, "
            + (waits.map { "waited for playback \($0) times" } ?? "all at once") + ", sound cache \(cache.hits) hits / \(cache.misses) misses so far"
        DiagnosticLog.write("request #\(job.gen) \(status): waited \(ms(job.submitted, t0)) ms to start, first audio after \(firstAudio.map { "\(ms(t0, $0)) ms" } ?? "none"), done in \(ms(t0, Date())) ms, \(how)")
    }
}
