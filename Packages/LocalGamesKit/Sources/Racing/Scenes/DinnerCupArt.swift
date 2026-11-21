#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// The Dinner Cup's 3D art (`RaceSceneArt` subclasses), by each scene's `art` key.
@MainActor
enum DinnerCupArt {
    static let arts: [String: RaceSceneArt.Type] = [:]
}
#endif
