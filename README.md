# 360 Player

A lightweight, fast player for 360° video on macOS, iOS and iPadOS 26.
It opens camera originals and common 360 formats directly and lets you look around with drag, pinch, keyboard or gyro.

| Source | Status |
| --- | --- |
| DJI `.OSV` (Avata 360, Osmo 360) | Phase 2 |
| Insta360 `.INSV` / `.LRV` (X5, X6, X4 and older) | Phase 2 |
| 2:1 equirectangular (APMP, Spherical V1/V2) | Phase 1 |
| VR180 (SBS, TB, MV-HEVC; left eye only) | Phase 1 |

No library or database: the app browses the cards and folders you open.

## Design docs

- [PRD](https://claude.ai/artifact/CMcpwTr7brvDwfJnK3BvY4)
- [UI design canvas](https://claude.ai/artifact/CqVvPPdw8onjLxq3noi6gA)
- [Engineering design](https://claude.ai/artifact/2B5UDm9xaWqNqpWLrxREUL)

## Requirements

Xcode 26, macOS 26 to build. Swift 6, Metal, AVFoundation and VideoToolbox only (no ffmpeg, no vendor SDKs).

## Sample footage

Clips are never committed. Put short clips in `SampleClips/` at the repo root (gitignored); corpus tests skip when it is missing.

## Repository layout

```
Packages/PlayerKit/       Swift package with all player logic, one target per module:
  MediaSource             where bytes come from (local files now, network later), camera file naming
  MediaProbe              MP4 box parser and format detection -> MediaDescriptor
  LensKit                 fisheye lens model and per-camera profiles (JSON)
  ProjectionMath          Swift mirror of the shader maths, unit tested
  RendererShared          ShaderTypes.h shared by Swift and Metal
  ViewControl             camera state, drag/pinch/keys, inertia, gyro
  PlaybackEngine          decode back-ends A (AVPlayer), B1 (compositor), B2 (own readers), benchmark
  SphereRenderer          Metal projection shader and MTKView host
  Spike                   `spike` command-line tool for Phase 0 measurements
App/                      SwiftUI app shells for macOS and iOS/iPadOS (XcodeGen: App/project.yml)
docs/spike.md             Phase 0 plan and results
```

## Build

```sh
swift test --package-path Packages/PlayerKit        # unit tests
brew install xcodegen && (cd App && xcodegen)       # generate App/Player360.xcodeproj
open App/Player360.xcodeproj
```
