#if os(macOS)
import XCTest
@testable import BoostCore

final class SpeechConnectionTests: XCTestCase {
    func testLateFailureCannotCloseReplacementOrFinishNewAudio() throws {
        let listener = NSXPCListener.anonymous()
        defer { listener.invalidate() }
        let channel = SpeechConnection()
        func acquire() -> NSXPCConnection {
            channel.acquire { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        }
        let ring = AudioRing()
        let first = acquire()
        let firstGeneration = ring.reset(producing: true)
        let interrupted = try XCTUnwrap(first.interruptionHandler)
        let invalidated = try XCTUnwrap(first.invalidationHandler)
        interrupted()
        let replacement = acquire()
        let nextGeneration = ring.reset(producing: true)
        XCTAssertFalse(first === replacement)
        invalidated()
        ring.finish(gen: firstGeneration)
        XCTAssertTrue(acquire() === replacement)
        XCTAssertFalse(ring.ready(gen: nextGeneration))
        ring.finish(gen: nextGeneration)
        XCTAssertTrue(ring.ready(gen: nextGeneration))
        channel.invalidate()
    }
}
#endif
