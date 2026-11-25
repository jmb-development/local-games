import Foundation
import GameCore

/// Starts and stops one discovery object (a MultipeerConnectivity browser or advertiser) safely.
///
/// Why this exists: stopping an `MCNearbyServiceBrowser` (or advertiser) cancels a Bonjour browse whose clean-up runs
/// later, from the main run loop. Releasing the stopped object before that clean-up has run crashes the app inside
/// CFNetwork (`_BrowserCancel` → `CFRunLoopSourceInvalidate` → `_CFAssertMismatchedTypeID`, seen on an iPhone in
/// November 2026). The old code stopped a browser and dropped it in the same moment whenever discovery was restarted
/// (back from the background, Local Network turned on, a cancelled invitation, leaving the Join screen).
///
/// The rules this type keeps, all on the main actor:
/// - **Never released early.** An object that was ever started is handed to `keep` (which holds it for
///   `retireAfter` seconds) when it is replaced or the switch is retired, never just dropped.
/// - **Never stopped twice, never started twice.** `stop` runs only on the started object, `start` only on a stopped one.
/// - **One object reused.** Turning discovery off and on (a host pausing its advertising mid-match, a client looking
///   for its host again) stops and starts the same object. Only `restart()` makes a fresh one.
/// - **No tight loops.** The same object is not started again within `settle` seconds of being stopped (the start
///   waits), and `restart()` makes at most one fresh object per `settle` (later calls fold into one that follows).
/// - **Off means off now.** `turnOff()` and `retire()` stop at once: a host that leaves stops advertising immediately.
@MainActor
final class DiscoverySwitch<Object: AnyObject> {
    /// How the switch makes, starts, stops and keeps objects. Kept apart so tests drive fakes.
    struct Hooks {
        /// Makes a fresh, stopped object.
        var make: () -> Object
        /// Starts it (`startBrowsingForPeers` / `startAdvertisingPeer`).
        var start: (Object) -> Void
        /// Stops it (`stopBrowsingForPeers` / `stopAdvertisingPeer`).
        var stop: (Object) -> Void
        /// Holds a replaced object for `retireAfter` seconds so its clean-up can finish (see the type's notes).
        var keep: (Object) -> Void
    }

    /// How long a stopped object rests before it is started again, and the least time between fresh objects.
    nonisolated static var settle: TimeInterval { 0.5 }

    /// The object in use (started or not), made on first need.
    private(set) var object: Object?
    /// True while `object` is started.
    private(set) var isOn = false
    /// What the owner asked for: discovery on or off.
    private(set) var wanted = false
    /// True once `retire()` ran: the switch does nothing more.
    private(set) var isRetired = false

    private let hooks: Hooks
    private let clock: any BotClock
    /// When `object` was last stopped (`clock.now`), for `settle`.
    private var lastStop: TimeInterval?
    /// When the last fresh object was made by `restart()`.
    private var lastRestart: TimeInterval?
    private var pendingStart: BotTimer?
    private var pendingRestart: BotTimer?

    init(clock: any BotClock, hooks: Hooks) {
        self.clock = clock
        self.hooks = hooks
    }

    /// The object, made now if there is none yet (a client needs its browser to invite even while not browsing).
    func currentObject() -> Object? {
        guard !isRetired else { return nil }
        if object == nil { object = hooks.make() }
        return object
    }

    /// Discovery should run. Starts now, or once the object has rested `settle` after its last stop.
    func turnOn() {
        guard !isRetired else { return }
        wanted = true
        reconcile()
    }

    /// Discovery should not run. Stops at once; the object is kept for reuse.
    func turnOff() {
        guard !isRetired else { return }
        wanted = false
        pendingStart?.cancel()
        pendingStart = nil
        stopIfOn()
    }

    /// A fresh object, as after the app was in the background (iOS may have stopped the old one without saying so).
    /// The old one is stopped and kept (`Hooks.keep`); the new one starts if discovery is wanted. Calls closer than
    /// `settle` to the last fresh object fold into one that follows it.
    func restart() { restart(waited: false) }

    /// `waited`: called by the timer that waited out `settle`, so it goes ahead (no second wait from rounding).
    private func restart(waited: Bool) {
        guard !isRetired else { return }
        if !waited, let lastRestart, clock.now - lastRestart < Self.settle {
            guard pendingRestart == nil else { return }
            pendingRestart = clock.schedule(after: lastRestart + Self.settle - clock.now) { [weak self] in
                guard let self else { return }
                self.pendingRestart = nil
                self.restart(waited: true)
            }
            return
        }
        lastRestart = clock.now
        pendingStart?.cancel()
        pendingStart = nil
        stopIfOn()
        if let old = object { hooks.keep(old) }
        object = nil
        lastStop = nil   // the fresh object has never run
        reconcile()
    }

    /// Stops for good and hands the object to `Hooks.keep`. Later calls do nothing.
    func retire() {
        guard !isRetired else { return }
        wanted = false
        pendingStart?.cancel()
        pendingStart = nil
        pendingRestart?.cancel()
        pendingRestart = nil
        stopIfOn()
        isRetired = true
        if let old = object { hooks.keep(old) }
        object = nil
    }

    private func stopIfOn() {
        guard isOn, let object else { return }
        hooks.stop(object)
        isOn = false
        lastStop = clock.now
    }

    /// `waited`: called by the timer that waited out `settle`, so it goes ahead (no second wait from rounding).
    private func reconcile(waited: Bool = false) {
        guard wanted, !isOn, pendingStart == nil, !isRetired else { return }
        if !waited, let lastStop, clock.now - lastStop < Self.settle {
            pendingStart = clock.schedule(after: lastStop + Self.settle - clock.now) { [weak self] in
                guard let self else { return }
                self.pendingStart = nil
                self.reconcile(waited: true)
            }
            return
        }
        guard let object = currentObject() else { return }
        hooks.start(object)
        isOn = true
    }
}
