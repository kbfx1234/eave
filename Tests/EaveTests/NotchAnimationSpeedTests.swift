import XCTest
@testable import Eave

final class NotchAnimationSpeedTests: XCTestCase {
    private var previousStoredSpeed: Any?

    override func setUp() {
        previousStoredSpeed = UserDefaults.standard.object(forKey: SettingsKey.notchAnimationSpeed)
    }

    override func tearDown() {
        if let previousStoredSpeed {
            UserDefaults.standard.set(previousStoredSpeed, forKey: SettingsKey.notchAnimationSpeed)
        } else {
            UserDefaults.standard.removeObject(forKey: SettingsKey.notchAnimationSpeed)
        }
    }

    func testExplicitNonPositiveSpeedClampsToMinimum() {
        XCTAssertEqual(NotchAnimationSpeed.clamped(0), 0.5)
        XCTAssertEqual(NotchAnimationSpeed.clamped(-1), 0.5)
    }

    func testSpeedIsClampedToTheSliderRange() {
        XCTAssertEqual(NotchAnimationSpeed.clamped(0.1), 0.5)
        XCTAssertEqual(NotchAnimationSpeed.clamped(99), 2.0)
        XCTAssertEqual(NotchAnimationSpeed.clamped(1.3), 1.3, accuracy: 0.0001)
    }

    func testHigherSpeedShortensTheSpringResponse() {
        XCTAssertEqual(
            NotchAnimationSpeed.response(base: 0.42, speed: 2.0),
            0.21,
            accuracy: 0.0001
        )
    }

    func testLowerSpeedLengthensTheSpringResponse() {
        XCTAssertEqual(
            NotchAnimationSpeed.response(base: 0.42, speed: 0.5),
            0.84,
            accuracy: 0.0001
        )
    }

    func testDefaultSpringResponseMatchesTheRedesign() {
        XCTAssertEqual(NotchAnimationMetrics.baseResponse, 0.28, accuracy: 0.0001)
    }

    func testStoredSpeedScalesTheSpringResponse() {
        UserDefaults.standard.set(2.0, forKey: SettingsKey.notchAnimationSpeed)

        XCTAssertEqual(NotchAnimationMetrics.response, 0.14, accuracy: 0.0001)
    }

    func testMissingStoredSpeedUsesNormalResponse() {
        UserDefaults.standard.removeObject(forKey: SettingsKey.notchAnimationSpeed)

        XCTAssertEqual(NotchAnimationMetrics.response, 0.28, accuracy: 0.0001)
    }
}
