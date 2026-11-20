# Notes for agents

- **Testing and CI:** read [TESTING.md](TESTING.md). Test locally before you push, don't sit polling CI, and when
  CI fails reproduce just the failing test locally. Never re-run the whole suite in CI to check one test.
- **No Mac CI:** never add macOS jobs, Xcode builds or archives to CI. John builds and archives the app in Xcode.
- Architecture and conventions: [ARCHITECTURE.md](ARCHITECTURE.md).
