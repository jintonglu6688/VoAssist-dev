import Foundation

@objc protocol SpeechRendering {
    func warm(_ schemeID: UUID)
    func render(_ ssml: String, schemeID: UUID, generation: Int, finished: @escaping () -> Void)
    func cancel(generation: Int)
}

@objc protocol SpeechPlayback {
    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void)
}
