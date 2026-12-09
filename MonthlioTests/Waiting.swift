import XCTest

extension XCTestCase {
    /// Yields to the other tasks until `condition` holds, failing after two
    /// seconds of wall time. For work another task finishes on its own (a
    /// stream delivering, a hop back to the main actor), where a fixed
    /// sleep flaked on a busy machine and a generous one slowed every run.
    @MainActor
    func waitUntil(_ description: String, file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("timed out waiting until \(description)", file: file, line: line)
                return
            }
            await Task.yield()
        }
    }
}
