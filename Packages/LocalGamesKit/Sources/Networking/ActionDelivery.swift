import GameCore

extension GameInfo {
    /// The channel clients send this game's actions on. Reliable MultipeerConnectivity delivery is ordered: one
    /// lost packet holds every later action until its retransmit lands (head-of-line blocking), so a joiner's
    /// 30 Hz steering arrives in bursts at range. Games that opt in with `sendsActionsUnreliably` (and have a
    /// `tickRate`, so the host keeps streaming acks) go unreliably; the host's per-peer `seq <= last` check
    /// drops inputs that arrive out of order.
    var actionSendMode: SendMode {
        tickRate != nil && sendsActionsUnreliably ? .unreliable : .reliable
    }
}
