<img width="1366" height="725" alt="image" src="https://github.com/user-attachments/assets/3c0fef59-ca1d-4518-857c-a22e6405b3aa" />
<img width="1366" height="726" alt="image" src="https://github.com/user-attachments/assets/09ae704a-b8d0-45ae-9d89-657347b9a72c" />
<div align="center">
  <img src="assets/icons/cutkel_logo.png" width="84" alt="Cutkel logo" />
  <h1>Cutkel</h1>
  <p><strong>v1.8.0 &middot; Built by Kosmoric — Free, Open-Source &amp; On-Device</strong></p>
  <p>Clean, fast, minimalist video editor for Windows, Android, and Linux.</p>
  <p>
    <a href="https://kosmoric.github.io/cutkel/"><strong>Website &amp; Download</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="https://github.com/kosmoric/cutkel/releases/latest"><strong>v1.8.0 Release</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="https://kynstel.pages.dev">Kynstel</a>
    &nbsp;&middot;&nbsp;
    <a href="https://kosmoric.github.io/scankel/">Scankel</a>
  </p>
</div>

---

## Privacy & Principles

- **Private & on-device editing** — zero login screens, zero accounts, zero telemetry; optional on-demand Piper voice packs download only when explicitly tapped and then run locally on your device.
- **Zero clutter** — no ads, no watermarks, no analytics, no telemetry.
- **Pure editing** — no built-in music library, no stock media, no templates, no cloud AI.
- **Strict monochrome UI** — matte black-and-white Kosmoric design system (`#09090B` / `#111113` / `#27272A` / `#FFFFFF`) with restrained subtle smoked-glass chrome, gliding liquid pill controls, and 60–120fps matte preview &amp; timeline surfaces.

## Features (v1.8.0)

- **Speed Ramping & Visual Effects (Desktop Pro)** — Interactive **Velocity Curve Editor** (`0.25x–8.0x`, presets `Montage`, `Hero`, `Bullet`, `Jump Cut`, `Flash In`, `Flash Out`, and custom draggable control points with exact live preview & piecewise FFmpeg A/V export), plus **Gaussian Blur**, cinematic **Glow / Bloom**, and **RGB Split** chromatic aberration on Video Clips, Overlays, and Adjustment Layers (powered by native GPU shaders on Impeller with full FFmpeg export parity).

- **Desktop Pro Motion & Compositing** — Interactive **Cubic Bezier Graph Editor** with draggable `P1`/`P2` handles (`Linear`, `Ease In-Out`, `Ease Out`, `Ease In`, `Fast-Slow-Fast`, `Overshoot`, and custom `(x1, y1, x2, y2)` curves matched in Preview and 8-segment FFmpeg Export), **Overlay Blending Modes** (`Normal`, `Screen`, `Add`, `Multiply`, `Overlay`, `Lighten`, `Darken`), dedicated **Adjustment Layer** track (global color grading, `.cube` 3D LUTs, and deterministic overscanned **Camera Shake**), and true dual-slot live **A → B Transition Preview** (`Crossfade`, `Slide Left/Right`, `Fade to Black`, `Fade to White`).

- **Unified 4-Tab Smoked-Glass Hub** — Seamless `Home | Projects | Tools | Settings` navigation in **English, Kurdish Sorani (کوردی سۆرانی), and Arabic (العربية)** with RTL support, a floating expanding-pill smoked-glass dock on mobile, and a collapsible floating smoked-glass sidebar on desktop.
- **Auto Silence Remover (Local Classic DSP)** — Detects dead air via configurable dB threshold (`-45 dB` to `-15 dB`), minimum silence duration (`0.2s–2.0s`), and speech padding (`0–300ms`) with live preview stats, one-tap ripple-cut + single-step Undo inside the Editor, AND a standalone **Remove Silence** jump-cut tool in the Tools Hub.
- **4K Proxy Editing Mode** — Generates fast-scrub `540p` intra-rich editing proxies (`libx264 -g 15 -bf 0`) in project cache for butter-smooth 4K timeline playback on phones & laptops, while Export, Snapshots, and Freeze Frame **always** render from original full-resolution media.
- **Media Tools Suite (13 Standalone Tools)** — Flagship **Image Compressor** (single & batch, 4 quality tiers, JPG/WebP, target KB, pinch-to-zoom compare) and **Video Compressor** (4 quality tiers or exact target MB bitrate), plus **Remove Silence**, **Text to Speech (Male Voices Only)** (local on-device Piper neural synthesis with on-demand male voice packs for English US/UK and Arabic), **Quick Trim**, **Video to Audio (MP3/WAV)**, **Mute Video**, **Merge Videos**, **Speed & Reverse**, **Resize / Aspect Ratio**, **Format Converter**, **Extract Frame (PNG)**, and **Burn Subtitles (.srt with Kurdish/Arabic RTL shaping)**.
- **Project Manager** — Create, open, rename, duplicate, search, sort, switch Grid/List view, and delete local projects with serialized atomic JSON persistence and 30-second auto-save.
- **Local Media Import** — Import your own video, image, and audio files with FFprobe metadata inspection and filmstrip thumbnails.
- **Multi-Track Timeline** — Text, Subtitle (`.srt`), PiP Overlay, Video (magnetic sequential), and Audio tracks with adaptive ruler, zoom/fit, magnetic snapping guide line, Duplicate Clip (`Ctrl+D`), Undo/Redo, and responsive Desktop & Mobile layouts.
- **Essential & Pro Editing** — Trim, split at playhead, delete, reorder, speed (`0.25x–4x`), mute & volume (`0%–200%`), aspect ratio (`16:9`, `9:16`, `1:1`, `4:5`, `4:3`, `21:9`, `Custom W:H`), and **Desktop Keyboard Shortcuts** cheat-sheet (`?`).
- **Keyframes (Transform & Opacity)** — Animate Scale, Position (X/Y), Rotation, and Opacity with linear or ease-in-out interpolation and white diamond markers on the timeline.
- **Crop, Rotate, Flip & Canvas Background** — Per-clip freeform/preset crop, 90° rotate + fine straightening (preserving transparent corners), horizontal/vertical flip, and **Solid Black / Solid White / Blurred Video** canvas fill.
- **Transitions & Extended Color Grading (`.cube` 3D LUTs)** — Crossfade, Fade to Black, Slide Left/Right (`0.2s–2.0s`), plus per-clip Brightness, Contrast, Saturation, Exposure, Temperature, Vignette, Sharpen, and local **`.cube` 3D LUT** import.
- **Picture-in-Picture Overlays, Chroma Key & Masks** — Secondary video/image track with drag-to-position, resize handle, opacity, **Chroma Key** (Green/Blue/Black/Custom Hex), **Corner Radius / Circle Mask**, transform, color grading, and keyframes.
- **Pro Audio Tools (Local Mic, DSP & On-Device TTS)** — Monochrome **audio waveforms** on both Video and Audio clips, **Audio Cleanup DSP** (**Denoise** + **Normalize** live in Preview and Export), **Detach Audio**, local **Voiceover Recorder** (3-2-1 countdown + real-time level meter), **Local Text to Speech (Male Voices Only)** directly from selected Text Clips or the Audio Drawer, and per-clip **Fade In / Fade Out** (`0.0s–5.0s`).
- **Kurdish / Arabic RTL Text & Custom Fonts** — Full bidirectional shaping (Kurdish Sorani, Arabic, Persian, English) with alignment, line/letter spacing, outline/stroke, drop shadow, reusable local `.ttf` / `.otf` font importer, and Flutter HarfBuzz PNG rasterization for 100% WYSIWYG export (no broken FFmpeg `drawtext`).
- **Manual `.srt` Subtitles & Text Animations** — UTF-8 `.srt` import/export, timeline editing, global subtitle styling (strictly manual, zero AI), and entrance/exit animations (`Fade`, `Slide Up`, `Slide Down`, `Scale Pop`).
- **Freeze Frame, Snapshot & Reverse Clip** — Insert a resizable 3s freeze frame at the playhead, save high-res PNG snapshots, and reverse video + audio via cached FFmpeg clips.
- **Pro Export (4K, Bitrate, GIF & Audio-Only)** — Export **MP4** (`720p`, `1080p`, `1440p 2K`, `2160p 4K` at `24/30/60 FPS` with Low / Balanced / High / Custom Mbps bitrate + live size estimate), palette-optimized **Animated GIF** (`10/15/24 FPS`), or **Audio-Only** (**MP3** / **WAV**) with progress bar, ETA, and safe cancellation.

## Downloads

Pre-built binaries are published on version tags (`v*`) via GitHub Actions:

- **Windows** — Native installer `.exe` (adds Desktop & Start Menu shortcuts, launches after setup) and portable `.zip`, both with bundled `ffmpeg.exe` / `ffprobe.exe`
- **Android** — Split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`)
- **Linux** — Debian/Ubuntu installer `.deb` (adds launcher entry & icon) and portable `x64` `.tar.gz` (requires system `ffmpeg`, `libmpv`, and `pulseaudio-utils`)

Visit the **[Cutkel website](https://kosmoric.github.io/cutkel/)** for automatic OS download detection, or browse **[GitHub Releases](https://github.com/kosmoric/cutkel/releases/latest)** directly.

## Build from Source

```bash
flutter pub get
flutter analyze
flutter test
flutter build windows --release   # or linux / apk --split-per-abi
```

On Windows, copy `ffmpeg.exe` and `ffprobe.exe` into `build/windows/x64/runner/Release/bin/` using:

```powershell
powershell -ExecutionPolicy Bypass -File packaging/windows/bundle_ffmpeg.ps1
```

## More by Kosmoric

- **[Kynstel](https://kynstel.pages.dev)** — AI platform by Kosmoric
- **[Scankel](https://kosmoric.github.io/scankel/)** — Free, open-source document scanner

## Licenses

See [LICENSE](LICENSE) and [docs/LICENSES.md](docs/LICENSES.md) for license terms and third-party notices (FFmpeg, `media_kit` / `libmpv`).
