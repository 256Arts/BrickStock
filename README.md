# BrickStock

A BrickLink inventory manager for iPhone, iPad and Mac, built in SwiftUI.

![BrickStock on Mac](.github/screenshot.png)

BrickStock is a native rewrite of [BrickStore](https://github.com/rgriebl/brickstore) by Robert Griebl,
the long-running BrickLink offline management tool. It reads and writes BrickStore's `.bsx` files and
uses BrickStore's catalog database, so the two work side by side.

## Features

- **Inventories** for a store, a collection, a build or a purchase, autosaved to iCloud Drive
- **BrickLink account**: store inventory, received orders, shopping carts and wanted lists
- **Store sync**: refreshes merge with your local edits and show conflicts instead of overwriting them
- **Orders**: a to-do queue (to pick, to ship, awaiting payment), a picking sheet sorted by location,
  and optional new-order notifications
- **Pricing**: price guides, one suggested-pricing strategy, and bulk edits such as "+10%"
- **Catalog browser** for adding items, changing item or color, and parting out sets
- **Import and export**: `.bsx`, BrickLink XML and CSV
- **Shortcuts and Spotlight** through App Intents, plus an optional local MCP server on Mac for AI assistants

## Building

Requires Xcode 27 (iOS, iPadOS and macOS 27).

The app's non-UI core is a separate Swift package, [BrickStoreKit](https://github.com/256Arts/BrickStoreKit),
referenced by local path (it pulls in [BrickKit](https://github.com/256Arts/BrickKit) automatically). Clone both side by side:

```sh
git clone https://github.com/256Arts/BrickStock.git
git clone https://github.com/256Arts/BrickStoreKit.git
open BrickStock/BrickStock.xcodeproj
```

Pick the `BrickStock` scheme (iPhone, iPad or Mac, OS 27). The `Screenshots` scheme runs the UI tests that
generate App Store screenshots.

Signing to your own team requires changing the bundle identifier and iCloud container.

## Contributing

Issues and pull requests are welcome. Agent and contributor notes on the app's structure are in
[AGENTS.md](AGENTS.md); non-UI changes belong in BrickStoreKit.

## License

BrickStock is derived from BrickStore, © 2004–2026 Robert Griebl, which is licensed under the
[GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html).
It is released under the same license; see [LICENSE](LICENSE).

All data from [bricklink.com](https://www.bricklink.com) is owned by BrickLink. BrickLink and LEGO are
trademarks of the LEGO Group, which does not sponsor, authorize or endorse this software.
