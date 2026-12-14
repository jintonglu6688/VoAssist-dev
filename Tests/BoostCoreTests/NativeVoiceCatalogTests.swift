import XCTest
@testable import BoostCore

final class NativeVoiceCatalogTests: XCTestCase {
    func testRepeatedAndConcurrentRequestsEnumerateOnlyOnce() {
        var loads = 0
        let catalog = NativeVoiceCatalog {
            loads += 1
            Thread.sleep(forTimeInterval: 0.01)
            return [.tingting, .samantha]
        }
        DispatchQueue.concurrentPerform(iterations: 50) { _ in
            XCTAssertEqual(catalog.entries().count, 2)
        }
        XCTAssertEqual(loads, 1, "连续朗读和多个合成器预热不能反复枚举系统声音")
    }
    func testRefreshAndInvalidationSeeChangedVoices() {
        var loads = 0
        let catalog = NativeVoiceCatalog {
            loads += 1
            return loads == 1 ? [.tingting] : [.tingting, .samantha]
        }
        XCTAssertEqual(catalog.entries().count, 1)
        XCTAssertEqual(catalog.entries(refresh: true).count, 2)
        XCTAssertEqual(catalog.entries().count, 2)
        XCTAssertEqual(loads, 2)
        catalog.invalidate()
        XCTAssertEqual(catalog.entries().count, 2)
        XCTAssertEqual(loads, 3)
    }
    func testEmptyCatalogIsCachedAsWell() {
        var loads = 0
        let catalog = NativeVoiceCatalog { loads += 1; return [] }
        XCTAssertTrue(catalog.entries().isEmpty)
        XCTAssertTrue(catalog.entries().isEmpty)
        XCTAssertEqual(loads, 1)
    }
}
