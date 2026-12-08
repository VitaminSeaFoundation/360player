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

Fill in per device. Clips are 5 to 10 s, release build.

| Device | Clip | Engine | Decode fps | Real-time factor | First frame | Peak memory | Thermal after 10 min | PTS mismatches |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| | Avata 360 .OSV 3840²×2 30 fps | B2 | | | | | | |
| | Avata 360 .OSV 3840²×2 30 fps | B1 | | | | | | |
| | X5 .INSV 8K | B2 | | | | | | |
| | X5 .INSV 8K | B1 | | | | | | |
| | X6 .INSV | B2 | | | | | | |
| | X5 .LRV proxy | A | | | | | | |

## Also to confirm with real files (guesses in code today)

- Which `.OSV` / `.INSV` video track is the front lens (code assumes the first track).
- `.LRV`: front lens on the left half (assumed).
- Camera model strings in `udta` (MediaProbe.cameraModel).
- Lens FOV and circle centre/radius per model (LensKit/Profiles, all `"verified": false`).
- Insta360 and DJI filename patterns (MediaSource/ClipNaming).
- Gyro axis mapping on iPhone (ViewControl/GyroSource).
