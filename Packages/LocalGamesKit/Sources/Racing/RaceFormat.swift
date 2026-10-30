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
}
