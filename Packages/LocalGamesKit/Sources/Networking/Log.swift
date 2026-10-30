import Foundation

/// Minimal print-based logging for the networking layer. Off by default; flip `Log.enabled` while debugging.
public enum Log {
    /// When false (the default) nothing is printed.
    nonisolated(unsafe) public static var enabled = false

    /// Prints `message` prefixed with `category` when logging is enabled. The message is only built when needed.
    public static func debug(_ category: String, _ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[LocalGames/\(category)] \(message())")
    }

    /// Like `debug`, marked as a warning.
    public static func warning(_ category: String, _ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[LocalGames/\(category)] ⚠️ \(message())")
    }
}
