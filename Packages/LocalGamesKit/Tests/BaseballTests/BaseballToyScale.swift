import XCTest
@testable import Baseball

/// The sizes the game ships at: the people at 0.4 (a base path about 11 figure-heights, as on a real field) and the
/// zone fitted to the batter's knees and chest (`SpoonBallProportions.figureScale`, `zoneFit`). The camera and pose
/// tests run at these sizes only; the knobs' other positions are not drawn in any build.
enum SpoonBallToyScale {
    static let figure: Float = 0.4
    static let fit: Float = 1

    /// Whether the sizes in force are this setting's (a test can read it to tell the two runs apart).
    static var isOn: Bool { SpoonBallProportions.figure == figure && SpoonBallProportions.fit == fit }

    static func setUp() {
        SpoonBallProportions.trying = figure
        SpoonBallProportions.tryingZoneFit = fit
    }

    static func tearDown() {
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
    }
}

/// The old look, the people at 1.0 and the zone as designed: not drawn in any build. Kept for the few checks that
/// compare against it (the zone fit moves no rule).
enum SpoonBallToday {
    static func setUp() {
        SpoonBallProportions.trying = 1
        SpoonBallProportions.tryingZoneFit = 0
    }

    static func tearDown() {
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
    }
}

/// The sizes the game ships at: clears any test override an earlier test left behind.
enum SpoonBallShipped {
    static func setUp() {
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
    }
}
