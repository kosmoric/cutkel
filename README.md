<div align="center">
  <img src="assets/icons/cutkel_logo.png" width="84" alt="Cutkel logo" />
  <h1>Cutkel</h1>
  <p><strong>Built by Kosmoric — Free, Open-Source &amp; Offline</strong></p>
  <p>Clean, fast, minimalist video editor for Windows, Android, Linux, and macOS.</p>
  <p>
    <a href="https://github.com/kosmoric/cutkel/releases/latest"><strong>Download Latest Release</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="https://kynstel.pages.dev">Kynstel</a>
    &nbsp;&middot;&nbsp;
    <a href="https://github.com/kosmoric/scankel">Scankel</a>
  </p>
</div>

---

## Privacy & Principles

- **100% offline** — zero internet requirements, zero login screens, zero accounts.
- **Zero clutter** — no ads, no watermarks, no analytics, no telemetry.
- **Pure editing** — no built-in music library, no stock media, no templates, no AI features or filters.
- **Strict monochrome UI** — matte black-and-white Kosmoric design system (`#09090B` / `#111113` / `#27272A` / `#FFFFFF`).

## Features

- **Project Manager** — Create, open, rename, search, sort, and delete local projects with atomic JSON persistence.
- **Local Media Import** — Import your own video, image, and audio files with FFprobe metadata inspection, filmstrip thumbnails, and audio waveforms.
- **Multi-Track Timeline** — Text, PiP Overlay, Video (magnetic sequential), and Audio tracks with adaptive ruler, zoom/fit, snap, drag-and-drop reorder, and Undo/Redo.
- **Essential Editing** — Trim start/end, split at playhead, delete, mute & volume (`0%–200%`), speed (`0.25x–4x`), and aspect ratio (`16:9`, `9:16`, `1:1`).
- **Transitions** — None, Crossfade, Fade to Black, Slide Left, and Slide Right (`0.2s–2.0s`) between adjacent clips.
- **Color Adjustments** — Per-clip Brightness, Contrast, Saturation, and Exposure sliders with live preview and one-click Reset.
- **Picture-in-Picture Overlays** — Secondary video/image track with drag-to-position, corner resize handle, opacity control, and color grading.
- **Text Overlays** — Customizable font size, bold, alignment, color, background box & opacity, drag positioning, and duration — rasterized to PNG for exact WYSIWYG export parity.
- **MP4 Export** — `720p` or `1080p`, `30` or `60` FPS (`H.264 / AAC`) with live progress bar, ETA, and safe cancellation.

## Downloads

Pre-built binaries are published automatically on version tags (`v*`) via GitHub Actions:

- **Windows** — Portable `.zip` (includes `cutkel.exe` and bundled `ffmpeg.exe` / `ffprobe.exe`)
- **Android** — `.apk`
- **Linux** — `x64` `.tar.gz` (requires system `ffmpeg` and `libmpv`)
- **macOS** — Build from source (manual DMG workflow included; not auto-published while hosted macOS runners queue)

Visit **[GitHub Releases](https://github.com/kosmoric/cutkel/releases/latest)** to download.

## Build from Source

```bash
flutter pub get
flutter analyze
flutter test
flutter build windows --release   # or linux / macos / apk
```

On Windows, copy `ffmpeg.exe` and `ffprobe.exe` into `build/windows/x64/runner/Release/bin/` using:

```powershell
powershell -ExecutionPolicy Bypass -File packaging/windows/bundle_ffmpeg.ps1
```

## More by Kosmoric

- **[Kynstel](https://kynstel.pages.dev)** — AI platform by Kosmoric
- **[Scankel](https://github.com/kosmoric/scankel)** — Free, offline document scanner

## Licenses

See [LICENSE](LICENSE) and [docs/LICENSES.md](docs/LICENSES.md) for license terms and third-party notices (FFmpeg, `media_kit` / `libmpv`).
