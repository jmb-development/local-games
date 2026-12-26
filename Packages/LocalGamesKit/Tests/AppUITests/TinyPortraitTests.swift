import XCTest
import GameCore
import RealtimeKit
@testable import AppUI

/// The round portraits (`TinyPortrait`): that everyone fits in theirs, and that anything a player changes about their face
/// changes the picture.
final class TinyPortraitTests: XCTestCase {
    private func picture(_ look: AvatarLook, size: Int = 64) -> TinyPortrait.Picture {
        TinyPortrait.picture(look, .person(look, paint: AvatarPalettes.shirt(look.shirt)), size: size)
    }

    func testEveryoneFitsInTheirPicture() {
        for hair in AvatarLook.hairNames.indices {
            for height in 0..<AvatarLook.heightNames.count {
                let p = picture(AvatarLook(head: 3, hair: hair, extra: hair == 3 ? 4 : 0, height: height)), n = p.size
                func solid(_ x: Int, _ y: Int) -> Bool { p.rgba[(y * n + x) * 4 + 3] > 0 }
                let what = "hair \(hair) height \(height)"
                XCTAssertTrue(solid(n / 2, n / 2), what)
                XCTAssertTrue((0..<n).contains { solid($0, n - 1) }, "\(what): the shoulders reach the bottom")
                XCTAssertFalse((0..<n).contains { solid(0, $0) || solid(n - 1, $0) }, "\(what): cut off at a side")
                // Only a bun or a bobble may touch the top.
                XCTAssertLessThan((0..<n).filter { solid($0, 0) }.count, n / 5, "\(what): cut off at the top")
            }
        }
    }

    func testWhatShowsIsInTheKey() {
        let plain = AvatarLook(hair: 1), size = 48, before = picture(plain, size: size)
        for part in AvatarLook.Part.allCases {
            for v in 0..<part.count where v != plain[part] {
                var look = plain
                look[part] = v
                guard TinyPortrait.key(look) == TinyPortrait.key(plain) else { continue }
                XCTAssertEqual(picture(look, size: size).rgba, before.rgba, "\(part) \(v) shows, so it belongs in the key")
                break
            }
        }
        XCTAssertNotEqual(TinyPortrait.key(AvatarLook(eyes: 1)), TinyPortrait.key(AvatarLook(eyes: 2)))
    }
}
