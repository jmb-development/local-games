import Foundation
import GameCore

/// When the host advertises its game ("join me"). Advertising costs peer-to-peer Wi-Fi airtime for as long as it
/// runs, and in a running match nobody new can play anyway, so the host goes quiet once a match is under way with
/// every player's phone here, and advertises again the moment anyone might be looking for it:
///
/// - in the lobby and on the game-over screen: always (friends join, and come back between rounds);
/// - in a running match: when a seat is held for a dropped player (`awayPlayers`), when a player in the match has no
///   connected phone, while a relaunched phone's old link is being checked (`linkProbes`), and when a player's phone
///   has been silent for `quietPeerTimeout` although the radio still reports it connected (a link that died
///   without the radio noticing: the relaunched phone has to find the host before that drop is reported);
/// - with the host's app in the background: off. A suspended app can't let anyone in, and an advertisement left up
///   outlives it: if iOS then ends the app, phones nearby can keep showing the dead game for minutes (the "goodbye"
///   never reaches them over a sleeping peer-to-peer link), next to the new one the host starts on reopening. Going
///   quiet while the app still runs withdraws it cleanly;
/// - with the session ended: left as it is (the transport is stopped);
/// - for `quietPeerTimeout` plus a ping round after the host's app comes back to the foreground, whoever looks connected: links that
///   died while it was suspended can still look up, and those phones are already looking for it;
/// - on a transport that can't pause discovery (`Transport.canPauseDiscovery`: FaceTime, solo): nothing changes.
///
/// While a match runs the host pings every player every `livenessPingInterval` (the ordinary ping, which every
/// phone answers), so a silent link is noticed within about `quietPeerTimeout`. The answers also fill
/// `roundTripTimes`, and tell when the stand-in's app has gone to sleep (`checkStandIn()`; on a call too). A dropped phone needs nothing new: it already remembers the host and looks for it by its
/// `PeerID` or its rejoin token, which the host advertises again as soon as the drop is seen.
extension HostSession {
    /// How often a running match pings every player.
    nonisolated public static let livenessPingInterval: TimeInterval = 2
    /// How long a player's phone may be silent (pings unanswered) before the host advertises again in case it is
    /// gone. A few pings, so one slow answer over a busy link doesn't turn advertising on.
    nonisolated public static let quietPeerTimeout: TimeInterval = 6

    /// True when phones nearby should be able to find this game; see the type's notes.
    public var wantsDiscoverable: Bool {
        guard transport.canPauseDiscovery, !hasLeft else { return true }
        if isInBackground { return false }
        guard let m = match, !m.isFinished else { return true }
        if !awayPlayers.isEmpty || !linkProbes.isEmpty { return true }
        if let until = advertiseAfterReturnUntil, clock.now < until { return true }
        return !missingFromMatch(m).isEmpty
    }

    /// Players in the running match who play from another phone that is not connected, or has been silent for
    /// `quietPeerTimeout`.
    func missingFromMatch(_ m: HostMatch) -> [PlayerID] {
        let connected = Set(transport.connectedPeers)
        let now = clock.now
        return m.players.map(\.id).filter { pid in
            guard m.active.contains(pid), pid != me.id, lobby.player(pid)?.isBot != true else { return false }
            guard let peer = peerOfPlayer[pid], connected.contains(peer) else { return true }
            guard let heard = lastHeard[peer] else { return true }
            return now - heard > Self.quietPeerTimeout
        }
    }

    /// Brings the transport's advertising (`Transport.setDiscoverable`) and the liveness pings in line with
    /// `wantsDiscoverable`. Cheap and idempotent: call it after anything that changes who is here.
    func updateDiscoverability() {
        let want = wantsDiscoverable
        if want != isDiscoverable {
            isDiscoverable = want
            NetworkLog.log("host: \(want ? "advertising again" : "everyone is here; advertising paused")")
            transport.setDiscoverable(want)
        }
        updateLivenessPings()
    }

    /// Every connected player counts as just heard from (a match starting, the host back in the foreground).
    func markAllHeard() {
        let now = clock.now
        for peer in transport.connectedPeers where playerOfPeer[peer] != nil { lastHeard[peer] = now }
    }

    /// Runs the liveness pings while a match is going with another phone in it, stops them otherwise.
    private func updateLivenessPings() {
        let needed = (transport.canPauseDiscovery || lobby.standInID != nil) && !hasLeft && !isInBackground
            && match.map { !$0.isFinished } == true && !playerPeers.isEmpty
        if !needed {
            livenessTimer?.cancel()
            livenessTimer = nil
            pingingSince = nil
        } else if livenessTimer == nil {
            pingingSince = pingingSince ?? clock.now
            scheduleLivenessPing()
        }
    }

    private func scheduleLivenessPing() {
        livenessTimer = clock.schedule(after: Self.livenessPingInterval) { [weak self] in
            self?.pump.perform { [weak self] in
                guard let self else { return }
                self.livenessTimer = nil
                guard !self.hasLeft else { return }
                self.checkStandIn()
                self.pingAll()
                self.updateDiscoverability()   // re-arms the next ping while it is still needed
            }
        }
    }
}
