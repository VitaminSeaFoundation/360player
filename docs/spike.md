# Phase 0 spike: dual-lens decode and rough stitch

Goal (engineering design, Phase 0): decode both lenses of one DJI `.OSV` and one Insta360 `.INSV` in sync on Mac and iPhone,
render a rough stitch, and measure fps, memory, first frame and heat for the two dual-track engines:

- **B1, compositor**: AVPlayer + custom `AVVideoCompositing` that packs both lens frames side by side with a Metal blit
  (`PlaybackEngine/DualLensCompositor.swift`). Keeps one clock, audio, seeking and later network playback in AVPlayer.
- **B2, own readers**: one `AVAssetReader` with an output per lens track, own host-time clock
  (`PlaybackEngine/DualReaderBackend.swift`). No pack copy; no audio in the spike.

Gate: dual decode proven on target devices, B1 or B2 chosen, minimum devices set.

## How to run

Mac, command line (fastest way to get numbers):

```sh
cd Packages/PlayerKit
swift run -c release spike probe ../../SampleClips/*.OSV ../../SampleClips/*.insv
swift run -c release spike bench ../../SampleClips/<clip>.OSV --seconds 10
swift run -c release spike corpus ../../SampleClips --seconds 5
```

`bench` decodes as fast as the hardware allows. A real-time factor of 1.0x or more means that path keeps up with playback.

Mac and iPhone/iPad, spike app:

```sh
brew install xcodegen
cd App && xcodegen && open Player360.xcodeproj
```

Set your team on the iOS target, run on the device, open a clip from Files, switch **Engine** between B1 and B2,
watch the stats line (video fps, missed ticks, memory, thermal), and press **Benchmark**.
For heat, play for 10 minutes and note the thermal state.

## Results

### Mac Studio, Apple M5 Max 36 GB, macOS 27.0.1, release build, 2026-12-08

Local SSD (decode-bound):

| Clip | Engine | Frame | Decode fps | Real-time factor | First frame | Peak RSS | PTS mismatches |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Insta360 .INSV, 2 × HEVC 3840², 50 fps | B2 | 3840×3840 ×2 | 200.9 | 4.02x | 156 ms | 75 MB | 0 |
| Insta360 .INSV, 2 × HEVC 3840², 50 fps | B1 | 7680×3840 packed | 195.5 | 3.91x | 84 ms | 78 MB | 0 |
| Insta360 .LRV, HEVC 2048×1024, 25 fps | A | 2048×1024 | 2579.5 | 103x | 85 ms | 30 MB | 0 |
| X5 .INSV, 2 × HEVC 5632² (8K), 29.97 fps | B2 | 5632×5632 ×2 | 91.7 | 3.06x | 96 ms | 92 MB | 0 |
| X5 .INSV, 2 × HEVC 5632² (8K), 29.97 fps | B1 | 11264×5632 packed | 91.8 | 3.06x | 74 ms | 95 MB | 0 |
| X6 .INSV, 2 × HEVC 3840², 50 fps (re-run) | B2 | 3840×3840 ×2 | 199.6 | 3.99x | 61 ms | 75 MB | 0 |
| X6 .INSV, 2 × HEVC 3840², 50 fps (re-run) | B1 | 7680×3840 packed | 195.2 | 3.90x | 100 ms | 80 MB | 0 |
| X5 .LRV, H.264 1664×832, 29.97 fps | A | 1664×832 | 1755.5 | 58.6x | 20 ms | 41 MB | 0 |

DJI Avata 360 .OSV over SMB from the NAS (2 × HEVC 3840², detected as Avata 360 from udta):

| Clip | Engine | Decode fps | Real-time factor | First frame | Peak RSS | PTS mismatches |
| --- | --- | --- | --- | --- | --- | --- |
| 59.94 fps clip A | B2 | 158.0 | 2.64x | 442 ms | 65 MB | 0 |
| 59.94 fps clip A | B1 | 181.2 | 3.02x | 332 ms | 66 MB | 0 |
| 59.94 fps clip B | B2 | 153.9 | 2.57x | 446 ms | 59 MB | 0 |
| 59.94 fps clip B | B1 | 182.7 | 3.05x | 349 ms | 67 MB | 0 |
| 29.97 fps clip C | B2 | 136.6 | 4.56x | 356 ms | 59 MB | 0 |
| 29.97 fps clip C | B1 | 140.8 | 4.70x | 276 ms | 66 MB | 0 |
| 29.97 fps clip D | B2 | 131.1 | 4.37x | 378 ms | 62 MB | 0 |
| 29.97 fps clip D | B1 | 136.0 | 4.54x | 285 ms | 62 MB | 0 |

NAS over SMB (network-bound, not a decode measurement): X6 .INSV 8.8 fps (B2) and 8.9 fps (B1), first frame 21 to 24 s;
X5 .LRV 99.8 fps; X6 .LRV 71.3 fps.

Findings so far:

- On the Mac, B1 matches or beats B2 (up to 15% faster on 60 fps DJI clips, within 3% on Insta360 50 fps), both about 4x real time, with lens PTS always equal.
  B1's pack copy costs nothing measurable here. iPhone numbers decide the gate.
- AVFoundation refuses `.insv`, `.lrv` and `.OSV` by extension (-11828 "Cannot Open"). Fixed with `AVURLAssetOverrideMIMETypeKey = video/mp4`
  in `PlaybackEngine/MediaAsset.swift`; every asset must be created through it.
- X5 originals are 2 × 5632×5632 HEVC; X6 and the other recent clip are 2 × 3840×3840 at 50 fps. Recent .LRV proxies are HEVC 2048×1024 (X5: H.264 1664×832).
- Camera model is never found in `udta`: Insta360 keeps it elsewhere (trailer or sidecar), still to parse.
- Playback from the NAS is far too slow for originals; network playback will need the proxy-first path.

### Still to measure

| Device | Clip | Engine | Decode fps | Real-time factor | First frame | Peak memory | Thermal after 10 min |
| --- | --- | --- | --- | --- | --- | --- | --- |
| iPhone | X6 .INSV 2 × 3840² 50 fps | B1, B2 | | | | | |
| iPhone | X5 .INSV 2 × 5632² | B1, B2 | | | | | |
| iPhone | Avata 360 .OSV | B1, B2 | | | | | |
| iPhone | .LRV proxy | A | | | | | |

## Also to confirm with real files (guesses in code today)

- Which `.OSV` / `.INSV` video track is the front lens (code assumes the first track).
- `.LRV`: front lens on the left half (assumed).
- Camera model: not in `udta` for Insta360; find it in the trailer or .insv.pb.
- Lens FOV and circle centre/radius per model (LensKit/Profiles, all `"verified": false`).
- Insta360 and DJI filename patterns (MediaSource/ClipNaming).
- Gyro axis mapping on iPhone (ViewControl/GyroSource).
