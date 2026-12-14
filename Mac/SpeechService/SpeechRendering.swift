import Foundation

@objc protocol SpeechRendering {
    func hello(_ version: Int, reply: @escaping (String?) -> Void)
    func catalogue(_ refresh: Bool, reply: @escaping (Data?, String?) -> Void)
    func warm(_ schemeID: UUID)
    func render(_ ssml: String, schemeID: UUID, generation: Int, finished: @escaping () -> Void)
    func cancel(generation: Int)
    /// 单声音合成：App 试听、草稿、校准共用的原始 PCM 接口。
    func synthesize(_ request: Data, generation: Int, finished: @escaping (String, String?) -> Void)
    func restart(reply: @escaping () -> Void)
    func shutdown(reply: @escaping () -> Void)
}

@objc protocol SpeechPlayback {
    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void)
    func segment(_ value: Int, generation: Int)
}
