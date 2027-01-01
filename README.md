# Unbar for macOS

A native Mac client for [Unbar](https://github.com/viahamed/unbar), which carries
your traffic to your own [Unbar server](https://github.com/viahamed/unbar-server)
inside ordinary DNS queries.

> **For educational purposes only.** All credit for Unbar goes to the
> [Unbar project](https://github.com/viahamed/unbar) and its authors. This is an
> independent Mac client built on their work, not an official release. See
> [Credits](#credits).

## Download

Get `Unbar-macos.zip` from the [latest release](https://github.com/mrjavadseydi/unbar-Macos/releases/latest),
unzip it and move `Unbar.app` to Applications. It runs on macOS 14 and later, on
Apple silicon and Intel. It is not notarized by Apple, so run this once before
opening it:

```bash
xattr -dr com.apple.quarantine /Applications/Unbar.app
```

## Build and run

You need Xcode, Go 1.26 or newer, and XcodeGen (`brew install go xcodegen`).

```bash
make run     # debug build, then open it
make app     # universal release build in build/Unbar.app
make test    # Swift, core and tunnel tests, in parallel
```

`make app` signs the app for your own Mac only. To give it to other people you
need an Apple Developer ID and notarization, or macOS will block it.

GitHub Actions runs the same tests and build on every push to `main` and every
pull request, and attaches the app to the run.

To publish a release, set `MARKETING_VERSION` in `project.yml`, commit, then push
a matching tag, such as `git tag v0.1.0 && git push origin v0.1.0`.

## Use it

1. Choose **Add Server** and paste an `unbar://` link, or add a subscription on the Servers page.
2. Press **Connect**.
3. If connecting is slow or fails, run a scan on the Resolvers page. The best 24 are saved.

**Use for the whole Mac** sets the system proxy while you are connected and puts
your previous proxy settings back afterwards. With it off, point single apps at
`127.0.0.1:1080` (SOCKS5) or `127.0.0.1:8080` (HTTP). **Change Ports** on the Home
page moves them, and reconnects if you are connected.

## What it does not do

- **It is a proxy, not a VPN.** Apps that ignore the Mac's proxy settings, such as
  many games and command-line tools, connect directly with your real address.
- **Force-quitting while connected leaves the system proxy set**, so browsers stop
  loading pages. Opening Unbar again repairs it. A normal quit does not have this problem.
- Not included yet: Psiphon, sharing over the local network, and a Persian interface.

## How it works

```
Unbar.app (SwiftUI) ── HTTP on 127.0.0.1 + one-time token ── unbar-core (Go) ── DNS ── your server
```

| Path | What it is |
|---|---|
| `App/Logic.swift` | Links, subscriptions, resolver lists and status rules. Covered by `Tests/`. |
| `App/AppModel.swift` | Connecting, reconnecting, failover, scans, settings |
| `App/Core.swift` | Starts the helper and talks to its API |
| `App/SystemProxy.swift` | Sets and restores the Mac's proxy |
| `core/`, `third_party/soar/` | Vendored Go core and tunnel; see `third_party/NOTICES.md` |

The token goes to the helper over stdin, never on the command line. The helper
exits when that pipe closes, so it cannot outlive the app. Servers and settings
are in `~/Library/Application Support/Unbar/config.json`, readable only by you.

## Credits

The protocol, the core and the brand mark are the work of the Unbar project:

- [viahamed/unbar](https://github.com/viahamed/unbar): the original app and the brand mark
- [viahamed/Unbar-dashboard](https://github.com/viahamed/Unbar-dashboard): the Go core used here
- [viahamed/unbar-windows](https://github.com/viahamed/unbar-windows): the helper entry point this one is adapted from
- [viahamed/unbar-server](https://github.com/viahamed/unbar-server): the server

The DNS tunnel is [Soar](https://github.com/getlantern/soar) by Lantern, as modified
by Unbar. Versions and licences are in [third_party/NOTICES.md](third_party/NOTICES.md).

## Licence

[GPL-3.0](LICENSE), like the Unbar core.
