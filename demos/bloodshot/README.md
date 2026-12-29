# Bloodshot in Ladder

Open a page in Ladder to play the video. Start with [Copper Relay](copper_relay.md). Change `beat` from `0.5s` to `0.75s` and the pin takes longer to reach the receiver. The lamp and flash still start at contact.

| Ladder page | Bloodshot source | Nonblank lines in the result block / original file |
| --- | --- | --- |
| [Copper Relay](copper_relay.md) | [copper_relay.blood](https://github.com/anomalyco/bloodshot/blob/51df0d87/src/examples/flagship/copper_relay.blood) | 31 / 111 |
| [Celadon in 3D](celadon_3d.md) | [celadon.blood](https://github.com/anomalyco/bloodshot/blob/51df0d87/src/examples/flagship/celadon.blood) | 25 / 174 |
| [Fur detail](fur_detail.md) | [fur_detail.blood](https://github.com/anomalyco/bloodshot/blob/51df0d87/skills/bloodshot/examples/fur_detail.blood) | 24 / 68 |

The counts exclude library code. Bloodshot includes command-line handling in the films. Ladder's shared [export script](render.jl) adds 43 lines, including the relay's stereo ticks and riser. Page playback is silent.

In Copper Relay, `RadialGradient` fills a plane from a centre point to a radius, spacing the colours evenly. The first gradient lights the background. Its `grain=0.08` adds a fixed, fine texture to soften visible colour steps. The others fade to transparent around the ports and the pin. Blur increases with the pin's speed. Bloodshot uses shutter samples and applies a film grade to the whole frame.

## Celadon

The [3D version](celadon_3d.md) uses Ladder's Metal ray tracer. It needs a Mac with ray tracing support. The player previews at up to 480 pixels across and two samples per pixel. File export uses the full requested resolution and sample count.

- `Lathe` turns a profile of radius and height pairs around the vertical axis. `Floor` curves up at the back when given a sweep radius.
- `Camera` looks at a target. Coordinates run right, up and towards the viewer. The vertical field of view is in degrees. The lens radius controls depth of field. The camera focuses on the near rim throughout the lift.
- `Material` takes linear RGB values. Each `AreaLight` points at a target and spreads its RGB power over a rectangle. Try doubling the width of the light on the left.

## Fur detail

Fur detail uses the same Metal tracer as Celadon. Each of 1,536 guides gives the root, midpoint and tip of a lock of eight curved hairs. Increase `clump` to gather the tips or `frizz` to pull individual strands away from the guide. The backlight shines through the tapered strands and casts shadows between them.

Both films hold the pose for one second at 320 × 240 and 60 fps. Ladder keeps the mesh and changes the scene seed each frame, tracing 32 samples per pixel with two bounces. The strand placement, scattering model and studio lights differ from Bloodshot's.

## Export

On macOS the app build includes a Metal bridge for Skia. For a source checkout, build it once with Xcode's command line tools installed. The build downloads the matching Skia source archive, checks its SHA-256 digest and caches it in `build/skia-metal`.

```sh
KIP_FROZEN=1 julia --project=. video/build_metal.jl
```

With Julia and ffmpeg on the path, run this from the Ladder root.

```sh
KIP_FROZEN=1 julia --project=. demos/bloodshot/render.jl
```

The script writes 60 fps MP4s to `build/bloodshot`. Append one or more names such as `copper_relay celadon_3d` to export just those pages.

For 2D video, `write("relay.mp4", relay, fps=60)` draws directly into AVFoundation’s shared Metal buffers on supported Macs. Ladder skips the CPU readback and raw frame pipe for H.264 exports to MP4, M4V and MOV. The Copper Relay demo still uses FFmpeg to add the audio track, copying the compressed video unchanged.

- Use `encoder=:avfoundation` to require the direct path. Rebuild the bridge if you have an older copy.
- Use `backend=:metal, encoder=:ffmpeg` to compare with Metal readback and x264.
- Use `backend=:cpu` for raster drawing with FFmpeg.

Automatic selection can fall back to FFmpeg or raster drawing during setup. Once drawing begins, an export error stops the job so callbacks never run twice. Edges, grain and file size can vary with the renderer and encoder. WebM and GIF use FFmpeg. Page playback and PNG export keep their existing drawing paths.

Celadon and Fur detail already trace rays on Metal. Automatic export skips the additional Skia GPU pass for these scenes.

The 3D renderer adds a small, fixed variation before rounding colours to eight bits. This keeps soft shadows smooth without making the grain dance between frames. The script uses `preserve_grain=true` to retain that fine detail in H.264. The resulting videos take more space.

Adapted from [Bloodshot](https://github.com/anomalyco/bloodshot/tree/51df0d87) under the [MIT license](LICENSE).
