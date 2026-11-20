import XCTest
@testable import Baseball

/// The size the camera is designed for and the knobs stand at: the people at 0.4 (a base path about 11
/// figure-heights, as on a real field) and the zone fitted to the batter's knees and chest
/// (`SpoonBallProportions.figureScale`, `zoneFit`). The camera tests run every check at both this and today's look
/// (the people at 1.0, the zone as designed, which the knobs can still be set back to): today's in their own
/// classes, through the test overrides (`SpoonBallToday`), and this setting, through the same overrides, in the
/// subclasses below.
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

/// Today's look, the people at 1.0 and the zone as designed: what the camera tests' own classes run at, through
/// the test overrides, whatever the knobs stand at.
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

/// Every framing check at the toy scale.
final class BaseballFramingToyScaleTests: BaseballFramingTests {
    override func setUp() {
        super.setUp()
        SpoonBallToyScale.setUp()
    }

    override func tearDown() {
        SpoonBallToyScale.tearDown()
        super.tearDown()
    }

    // Linux finds only the tests a class declares itself, so each inherited test is declared again here.
    override func testCameraFollowsTheTabletopGrammar() { super.testCameraFollowsTheTabletopGrammar() }
    override func testTheWholePlayIsOnEveryScreen() throws { try super.testTheWholePlayIsOnEveryScreen() }
    override func testTheHUDCornersStayClear() throws { try super.testTheHUDCornersStayClear() }
    override func testThePiecesAreToySizedAndStillRead() throws { try super.testThePiecesAreToySizedAndStillRead() }
    override func testTheBattingShotIsBehindThePlate() throws { try super.testTheBattingShotIsBehindThePlate() }
    override func testTheZoneFrameIsBigCentredAndClearOfTheHUD() throws { try super.testTheZoneFrameIsBigCentredAndClearOfTheHUD() }
    override func testThePitcherStandsClearAboveTheZone() throws { try super.testThePitcherStandsClearAboveTheZone() }
    override func testThePitchComesAtTheCameraAndGrows() throws { try super.testThePitchComesAtTheCameraAndGrows() }
    override func testALowPitchRestsOnThePlate() { super.testALowPitchRestsOnThePlate() }
    override func testTheBatterAndTheCatcherStandClearOfTheZone() throws { try super.testTheBatterAndTheCatcherStandClearOfTheZone() }
    override func testTheMittNeverCoversAStrike() throws { try super.testTheMittNeverCoversAStrike() }
    override func testTheBatterShufflesInsideTheBox() { super.testTheBatterShufflesInsideTheBox() }
    override func testTheSpoonRingReadsAndStaysClearOfTheControls() throws { try super.testTheSpoonRingReadsAndStaysClearOfTheControls() }
    override func testTheClosingRingMeetsTheBall() throws { try super.testTheClosingRingMeetsTheBall() }
    override func testTheZoneGlowsAtTheMoment() { super.testTheZoneGlowsAtTheMoment() }
    override func testTheWholeFieldSitsClearOfTheBattingHUD() throws { try super.testTheWholeFieldSitsClearOfTheBattingHUD() }
    override func testTheWallEndsJustUnderTheTopRow() throws { try super.testTheWallEndsJustUnderTheTopRow() }
    override func testTheBattingControlsSitInTheirCorners() { super.testTheBattingControlsSitInTheirCorners() }
    override func testTheFieldIsABoardOnACloth() { super.testTheFieldIsABoardOnACloth() }
    override func testThePitchingShotIsRaisedBehindThePlate() throws { try super.testThePitchingShotIsRaisedBehindThePlate() }
    override func testTheCatcherStaysBehindThePlateInEveryShot() throws { try super.testTheCatcherStaysBehindThePlateInEveryShot() }
    override func testTheBallWaitsBesideThePitcher() throws { try super.testTheBallWaitsBesideThePitcher() }
    override func testThePitchingShotShowsTheZoneClearOfThePad() throws { try super.testThePitchingShotShowsTheZoneClearOfThePad() }
    override func testTheBatterStandsBesideThePlate() { super.testTheBatterStandsBesideThePlate() }
    override func testBallBoostGrowsWithDistanceAndIsCapped() { super.testBallBoostGrowsWithDistanceAndIsCapped() }
    override func testFarFieldersAreClearOfTheTopStripInThePitchingShot() throws { try super.testFarFieldersAreClearOfTheTopStripInThePitchingShot() }
    override func testRunnersStandBesideTheFieldersOnTheBases() throws { try super.testRunnersStandBesideTheFieldersOnTheBases() }
    override func testTheFieldShotKeepsTheWallInTheClear() throws { try super.testTheFieldShotKeepsTheWallInTheClear() }
    override func testEveryPitchNoteFitsItsPill() { super.testEveryPitchNoteFitsItsPill() }
    override func testTheBattingHUDGoesWithTheBattingShot() throws { try super.testTheBattingHUDGoesWithTheBattingShot() }
    override func testThePitchShotsLookAlongThePitch() throws { try super.testThePitchShotsLookAlongThePitch() }
    override func testThePlateSideShotKeepsTheWholePitchClearOfTheBattingHUD() throws { try super.testThePlateSideShotKeepsTheWholePitchClearOfTheBattingHUD() }
    override func testThePlateSideShotKeepsTheBattingShotsRequirements() throws { try super.testThePlateSideShotKeepsTheBattingShotsRequirements() }
    override func testThePitchersViewKeepsItsRequirements() throws { try super.testThePitchersViewKeepsItsRequirements() }
    override func testThePitchersViewShowsTheOtherPiecesAsAccepted() throws { try super.testThePitchersViewShowsTheOtherPiecesAsAccepted() }
    override func testTheCameraIsInThePitchShotByTheRelease() throws { try super.testTheCameraIsInThePitchShotByTheRelease() }
    override func testEachPhonePicksItsShot() throws { try super.testEachPhonePicksItsShot() }
    override func testEveryPhoneCutsStraightOntoThePlayAtTheToyScale() throws {
        try super.testEveryPhoneCutsStraightOntoThePlayAtTheToyScale()
    }
    override func testLeavingThePlateForTheFieldShotEases() { super.testLeavingThePlateForTheFieldShotEases() }
    override func testOnlyThePitcherLooksInFromTheMound() throws { try super.testOnlyThePitcherLooksInFromTheMound() }
    override func testAPadTouchAimsAtTheSameSideOfTheScreen() throws { try super.testAPadTouchAimsAtTheSameSideOfTheScreen() }
    override func testABallCallKeepsTheCloseShot() throws { try super.testABallCallKeepsTheCloseShot() }
    override func testTheCameraGlidesAndSettles() { super.testTheCameraGlidesAndSettles() }
}

/// Every follow-camera check at the toy scale.
class BaseballFollowCameraToyScaleTests: BaseballFollowCameraTests {
    override func setUp() {
        super.setUp()
        SpoonBallToyScale.setUp()
    }

    override func tearDown() {
        SpoonBallToyScale.tearDown()
        super.tearDown()
    }

    // Linux finds only the tests a class declares itself, so each inherited test is declared again here.
    override func testThePlaysCoverEveryKindOfBall() { super.testThePlaysCoverEveryKindOfBall() }
    override func testTheBallAndTheChasingFielderStayInThePicture() { super.testTheBallAndTheChasingFielderStayInThePicture() }
    override func testTheGloveRingReadsAtTheCatch() throws { try super.testTheGloveRingReadsAtTheCatch() }
    override func testTheCatchShowsTheFieldAroundIt() throws { try super.testTheCatchShowsTheFieldAroundIt() }
    override func testTheMovingCameraKeepsTheTabletopGrammar() { super.testTheMovingCameraKeepsTheTabletopGrammar() }
    override func testThePictureNeverJumpsOrWobbles() { super.testThePictureNeverJumpsOrWobbles() }
    override func testALateCallHoldsTheCameraOnTheCatch() throws { try super.testALateCallHoldsTheCameraOnTheCatch() }
    override func testThePullClockOnlyRunsForwardOnTheCatchersPhone() throws { try super.testThePullClockOnlyRunsForwardOnTheCatchersPhone() }
    override func testTheCameraNeverGoesBackToTheCatch() { super.testTheCameraNeverGoesBackToTheCatch() }
    override func testTheBasesAreOnScreenThroughEveryThrowWindow() throws { try super.testTheBasesAreOnScreenThroughEveryThrowWindow() }
    override func testAHomeRunIsFollowedOutWithTheTrotInThePicture() throws { try super.testAHomeRunIsFollowedOutWithTheTrotInThePicture() }
    override func testTheHomeRunBannerIsClearOfTheTrot() throws { try super.testTheHomeRunBannerIsClearOfTheTrot() }
    override func testTheBattersCameraMovesOneWayThroughContact() throws { try super.testTheBattersCameraMovesOneWayThroughContact() }
    override func testReduceMotionKeepsTheFixedShots() throws { try super.testReduceMotionKeepsTheFixedShots() }
    override func testTheCameraIsDeterministic() throws { try super.testTheCameraIsDeterministic() }
    override func testTheForcedBasesMaskMatchesTheRules() { super.testTheForcedBasesMaskMatchesTheRules() }
    override func testTheFollowFramingKeepsItsPointsInItsBox() throws { try super.testTheFollowFramingKeepsItsPointsInItsBox() }
    override func testAFoulPopUpIsFollowed() throws { try super.testAFoulPopUpIsFollowed() }
}

/// Every follow-camera check at the toy scale on plays with real batted-ball flight off (the old flight, as App
/// Store builds play while `Baseball.realFlightInAppStoreBuilds` is off), so the shots work with both.
final class BaseballFollowCameraFlightOffTests: BaseballFollowCameraToyScaleTests {
    override func setUp() {
        super.setUp()
        BaseballFollowCameraTests.flight = false
    }

    override func tearDown() {
        BaseballFollowCameraTests.flight = Baseball.realFlight
        super.tearDown()
    }

    // Linux finds only the tests a class declares itself, so each inherited test is declared again here.
    override func testThePlaysCoverEveryKindOfBall() { super.testThePlaysCoverEveryKindOfBall() }
    override func testTheBallAndTheChasingFielderStayInThePicture() { super.testTheBallAndTheChasingFielderStayInThePicture() }
    override func testTheGloveRingReadsAtTheCatch() throws { try super.testTheGloveRingReadsAtTheCatch() }
    override func testTheCatchShowsTheFieldAroundIt() throws { try super.testTheCatchShowsTheFieldAroundIt() }
    override func testTheMovingCameraKeepsTheTabletopGrammar() { super.testTheMovingCameraKeepsTheTabletopGrammar() }
    override func testThePictureNeverJumpsOrWobbles() { super.testThePictureNeverJumpsOrWobbles() }
    override func testALateCallHoldsTheCameraOnTheCatch() throws { try super.testALateCallHoldsTheCameraOnTheCatch() }
    override func testThePullClockOnlyRunsForwardOnTheCatchersPhone() throws { try super.testThePullClockOnlyRunsForwardOnTheCatchersPhone() }
    override func testTheCameraNeverGoesBackToTheCatch() { super.testTheCameraNeverGoesBackToTheCatch() }
    override func testTheBasesAreOnScreenThroughEveryThrowWindow() throws { try super.testTheBasesAreOnScreenThroughEveryThrowWindow() }
    override func testAHomeRunIsFollowedOutWithTheTrotInThePicture() throws { try super.testAHomeRunIsFollowedOutWithTheTrotInThePicture() }
    override func testTheHomeRunBannerIsClearOfTheTrot() throws { try super.testTheHomeRunBannerIsClearOfTheTrot() }
    override func testTheBattersCameraMovesOneWayThroughContact() throws { try super.testTheBattersCameraMovesOneWayThroughContact() }
    override func testReduceMotionKeepsTheFixedShots() throws { try super.testReduceMotionKeepsTheFixedShots() }
    override func testTheCameraIsDeterministic() throws { try super.testTheCameraIsDeterministic() }
    override func testTheForcedBasesMaskMatchesTheRules() { super.testTheForcedBasesMaskMatchesTheRules() }
    override func testTheFollowFramingKeepsItsPointsInItsBox() throws { try super.testTheFollowFramingKeepsItsPointsInItsBox() }
    override func testAFoulPopUpIsFollowed() throws { try super.testAFoulPopUpIsFollowed() }
}

/// Every swing check at the toy scale: the spoon and the batter in the batting shot as it is designed there.
final class BaseballSwingToyScaleTests: BaseballSwingTests {
    override func setUp() {
        super.setUp()
        SpoonBallToyScale.setUp()
    }

    override func tearDown() {
        SpoonBallToyScale.tearDown()
        super.tearDown()
    }

    // Linux finds only the tests a class declares itself, so each inherited test is declared again here.
    override func testTheSpoonIsAWoodenSpoonOfOneSize() { super.testTheSpoonIsAWoodenSpoonOfOneSize() }
    override func testTheSpoonNeverStretches() { super.testTheSpoonNeverStretches() }
    override func testAtContactTheSpoonLiesThroughTheRing() { super.testAtContactTheSpoonLiesThroughTheRing() }
    override func testARemoteSwingMeetsItsRingAtContact() { super.testARemoteSwingMeetsItsRingAtContact() }
    override func testTheBatterStepsInOnlyALittle() { super.testTheBatterStepsInOnlyALittle() }
    override func testTheSpoonStaysAboveTheTable() { super.testTheSpoonStaysAboveTheTable() }
    override func testTheBatterWaitsInAReadyStance() { super.testTheBatterWaitsInAReadyStance() }
    override func testTheSpoonMovesSmoothly() { super.testTheSpoonMovesSmoothly() }
    override func testTeamRingsSitOutsideTheFootAndApart() { super.testTeamRingsSitOutsideTheFootAndApart() }
    override func testTeamRingsSitAboveEveryLine() { super.testTeamRingsSitAboveEveryLine() }
    override func testTheSpoonAndTheBatterStayInTheBattingShot() throws { try super.testTheSpoonAndTheBatterStayInTheBattingShot() }
}
