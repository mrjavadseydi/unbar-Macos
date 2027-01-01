# Third-party notices

Unbar for macOS is GPL-3.0 (see `LICENSE`). It ships:

| Component | Where | Source | Licence |
|---|---|---|---|
| Unbar core | `core/` | [viahamed/Unbar-dashboard](https://github.com/viahamed/Unbar-dashboard) 1.0.4, commit `2a063e0` | GPL-3.0 |
| Helper entry point | `core/cmd/unbar-core/` | adapted from [viahamed/unbar-windows](https://github.com/viahamed/unbar-windows) 1.1.1, commit `8d5ae78` | GPL-3.0 |
| Soar DNS tunnel, as modified by Unbar | `third_party/soar/` | same Unbar-dashboard commit | `third_party/soar/LICENSE` |
| Resolver and address data in Soar | `third_party/soar/data/` | see `third_party/soar/data/THIRD_PARTY.md` | as listed there |
| `golang.org/x/*` modules | `core/go.mod` | [go.dev](https://pkg.go.dev/golang.org/x) | BSD-3-Clause |
| App icon | `App/Assets.xcassets` | drawn from the [viahamed/unbar](https://github.com/viahamed/unbar) brand mark | GPL-3.0 repository |

The only change to the vendored core is in a test helper
(`core/reuseport_test.go`), which used Linux's `SO_REUSEPORT` value on every OS.
