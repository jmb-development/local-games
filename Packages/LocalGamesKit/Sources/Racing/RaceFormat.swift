import Foundation

/// Text helpers shared by the reducer (headlines, standings) and the HUD.
public enum RaceFormat {
    /// "1:02.34" (or "42.10" under a minute).
    public static func time(_ seconds: Double) -> String {
        let hundredths = Int((max(0, seconds.isFinite ? seconds : 0) * 100).rounded())
        let minutes = hundredths / 6000
        let secs = (hundredths / 100) % 60
        let frac = hundredths % 100
        let tail = (secs < 10 && minutes > 0 ? "0" : "") + "\(secs)." + (frac < 10 ? "0" : "") + "\(frac)"
        return minutes > 0 ? "\(minutes):\(tail)" : tail
    }

    /// "1st", "2nd", "3rd", "4th", …
    public static func ordinal(_ n: Int) -> String {
        let mod100 = abs(n) % 100, mod10 = abs(n) % 10
        if (11...13).contains(mod100) { return "\(n)th" }
        switch mod10 {
        case 1: return "\(n)st"
        case 2: return "\(n)nd"
        case 3: return "\(n)rd"
        default: return "\(n)th"
        }
    }

    /// The racer count beside my big place in the race HUD: "/ 4" (so it reads "2nd / 4", like "LAP 2 / 3").
    public static func racerCount(_ racers: Int) -> String { "/ \(racers)" }

    /// What VoiceOver reads for my place: "2nd of 4".
    public static func spokenPlace(_ place: Int, of racers: Int) -> String { "\(ordinal(place)) of \(racers)" }

    /// The race clock in whole seconds, "0:07" or "1:02" (what the HUD shows while racing).
    public static func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds.isFinite ? min(seconds, 359_999) : 0))
        let secs = whole % 60
        return "\(whole / 60):" + (secs < 10 ? "0" : "") + "\(secs)"
    }

    /// "1 pt", "12 pts".
    public static func points(_ n: Int) -> String { n == 1 ? "1 pt" : "\(n) pts" }

    /// The numeral the start countdown shows for `remaining` seconds left: 3, 2, 1 (never 0 or above 3).
    public static func countdownNumeral(remaining: Double) -> Int {
        guard remaining.isFinite else { return 1 }
        return min(3, max(1, Int(remaining.rounded(.up))))
    }

    /// Whether the small track label shows over the numeral: during the "3" only, so the countdown stays three
    /// seconds and every number shows.
    public static func showsTrackLabel(remaining: Double) -> Bool { countdownNumeral(remaining: remaining) == 3 }

    /// The one-line track label over the "3": "Toy Box Hairpins · Race 2 of 4" in a cup, otherwise
    /// "Toy Box Hairpins · Medium track".
    public static func trackLabel(name: String, difficulty: String, cupRace: Int? = nil, cupRaces: Int? = nil) -> String {
        if let cupRace, let cupRaces { return "\(name) · Race \(cupRace + 1) of \(cupRaces)" }
        return "\(name) · \(difficulty) track"
    }

    /// Finishing within this many seconds of the car ahead counts as "so close".
    public static let closeFinishGap: Double = 2

    /// The finish card's heading: "You win", "3rd place", or "Finished" in a time trial.
    public static func finishTitle(place: Int, isSolo: Bool) -> String {
        if isSolo { return "Finished" }
        return place == 1 ? "You win" : "\(ordinal(place)) place"
    }

    /// The line under a 2nd-or-lower finish: "So close — try again" within `closeFinishGap` seconds of the car
    /// ahead, otherwise "Nice drive". `nil` for a win or a time trial.
    public static func finishCheer(place: Int, isSolo: Bool, gapToCarAhead: Double?) -> String? {
        guard !isSolo, place > 1 else { return nil }
        if let gap = gapToCarAhead, gap <= closeFinishGap { return "So close — try again" }
        return "Nice drive"
    }
}
