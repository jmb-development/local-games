# Notes for agents

- **Testing and CI:** read [TESTING.md](TESTING.md). Test locally before you push, don't sit polling CI, and when
  CI fails reproduce just the failing test locally. Never re-run the whole suite in CI to check one test.
- **CI runs everything:** all tests on Linux and Mac plus the iOS app build, on every pull request, on GitHub's
  standard runners. Use only those (never self-hosted, `-large` or `-xlarge`), and never add signing, archiving,
  uploads or secrets: John archives the app in Xcode.
- **Changing how something looks:** don't work blind. CI takes pictures of every screen and game on an iPhone and an iPad
  simulator; look at them before and after ([docs/SCREENSHOTS.md](docs/SCREENSHOTS.md)).
- Architecture and conventions: [ARCHITECTURE.md](ARCHITECTURE.md).
