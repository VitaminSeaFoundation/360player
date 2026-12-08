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
