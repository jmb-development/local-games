import Foundation

/// Minimal print-based logging for the networking layer (OSLog is unavailable on Linux).
public enum NetworkLog {
    /// When true, `log` prints to standard output. Off by default so tests stay quiet. Set it once at launch.
    nonisolated(unsafe) public static var enabled = false

    /// Prints `message` prefixed with `[net]` when `enabled` is true. The message is not evaluated otherwise.
    public static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[net] \(message())")
    }
}
