# FlowLens

A read-only macOS app for visualizing active network traffic and local listening ports, built with SwiftUI.

It reads per-process socket stats from macOS's built-in `nettop` tool, so it runs without a Network Extension, firewall rules, or root privileges.

![FlowLens main window](docs/images/flow_canvas.jpg)

## What it does

- **App-to-destination flow view:** Maps active macOS apps to remote hosts and providers, showing live download and upload throughput. Click any node to focus on its connections.
- **Local ports view:** Lists local listening services (`node`, `postgres`, `Docker`, `vite`, `redis`, etc.) with PIDs, working directories, TCP states, and loopback or LAN bindings. Includes quick actions to open or copy `localhost` URLs.
- **Pause and history scrubber:** Pause live updates and scrub back through recent snapshots, then export the current snapshot to JSON or CSV.
- **Process and port summaries:** Select any node in the inspector to view a short explanation built from local metadata (code signing, common macOS daemons and ports) and macOS `FoundationModels` when available.
- **Menu bar popover:** Shows current down/up rates, a short history graph, and the top active apps from the menu bar.
- **Mock data mode:** Toggle simulated traffic (`Cmd+M`) to test the UI without live connections.

| Local Ports | App Icon & Menu Bar |
| :---: | :---: |
| ![Local Ports](docs/images/local_ports.jpg) | ![Menu Bar](docs/images/icon_menubar.jpg) |

## How it works

- `NetTopStreamService` keeps a single `/usr/bin/nettop -n -d -L 0 -s 2 -x -J interface,state,bytes_in,bytes_out` process running and parses CSV frames line by line.
- `ProcessMetadataResolver` maps PIDs back to full app names, parent app bundles, icons, executable paths, working directories (`proc_pidinfo`), and code-signing info.
- `EndpointClassifier` groups common IP ranges (Apple, Cloudflare, Google, AWS, Fastly, GitHub, Microsoft, Meta, Akamai, local LAN/loopback) and runs non-blocking reverse DNS lookups locally.

## Requirements

- macOS 26.0+
- Swift 6.2+ / Xcode 26+

## Build and run

```bash
# Run unit tests
swift test

# Run directly
swift run FlowLens

# Build a standalone FlowLens.app bundle
./scripts/build_app.sh
open dist/FlowLens.app
```

Because FlowLens invokes `/usr/bin/nettop`, it is built as a non-sandboxed direct-download macOS app rather than a Mac App Store app.

## License

MIT. See [LICENSE](LICENSE).
