import XCTest
@testable import VerbEngine

final class AudioWarmUpTests: XCTestCase {
    /// Makes and drops an output unit only: no device, no microphone, no permission.
    func testWarmUpFinishesAndSaysSo() {
        AudioWarmUp.run()
        XCTAssertTrue(AudioWarmUp.done)
    }
}
