#if DEBUG
import GameCore

extension HostSession {
    /// DEBUG only: ends the running match now with `result`, as if the game had reached it (`-LGDebugScreen over:<game>`).
    public func debugFinish(with result: GameResult) {
        pump.perform { [weak self] in
            guard let self, let match = self.match else { return }
            self.finish(match, result: result)
        }
    }
}
#endif
