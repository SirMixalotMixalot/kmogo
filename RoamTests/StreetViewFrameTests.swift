import XCTest
@testable import Roam

@MainActor
final class StreetViewFrameTests: XCTestCase {
    func testPreviousFrameRemainsUntilReplacementIsRendered() async {
        let store = StreetViewFrameStore<Int>()
        await store.load { 1 }
        let started = expectation(description: "Rendering replacement")
        var continuation: CheckedContinuation<Int, Never>?
        let pending = Task {
            await store.load {
                await withCheckedContinuation {
                    continuation = $0
                    started.fulfill()
                }
            }
        }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(store.frame, 1)
        XCTAssertTrue(store.isLoading)
        continuation?.resume(returning: 2)
        await pending.value
        XCTAssertEqual(store.frame, 2)
        XCTAssertFalse(store.isLoading)
    }

    func testFailedRenderKeepsPreviousFrame() async {
        let store = StreetViewFrameStore<Int>()
        await store.load { 1 }
        await store.load { throw URLError(.badServerResponse) }
        XCTAssertEqual(store.frame, 1)
        XCTAssertFalse(store.isLoading)
    }

    func testLateRenderCannotOverwriteANewerStreet() async {
        let store = StreetViewFrameStore<Int>()
        let started = expectation(description: "Old render started")
        var continuation: CheckedContinuation<Int, Never>?
        let old = Task {
            await store.load {
                await withCheckedContinuation {
                    continuation = $0
                    started.fulfill()
                }
            }
        }
        await fulfillment(of: [started], timeout: 2)
        await store.load { 2 }
        continuation?.resume(returning: 1)
        await old.value
        XCTAssertEqual(store.frame, 2)
        XCTAssertFalse(store.isLoading)
    }

    func testClosingThePreviewDiscardsAnInFlightRender() async {
        let store = StreetViewFrameStore<Int>()
        await store.load { 1 }
        let started = expectation(description: "Render in flight")
        var continuation: CheckedContinuation<Int, Never>?
        let pending = Task {
            await store.load {
                await withCheckedContinuation {
                    continuation = $0
                    started.fulfill()
                }
            }
        }
        await fulfillment(of: [started], timeout: 2)
        store.cancel()
        continuation?.resume(returning: 2)
        await pending.value
        XCTAssertEqual(store.frame, 1)
        XCTAssertFalse(store.isLoading)
    }
}
