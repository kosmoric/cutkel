# Open-Source Licenses & Third-Party Attributions

Cutkel's source code is licensed under the **MIT License** (`Copyright (c) 2026 Kosmoric`). See [LICENSE](../LICENSE).

## Bundled / Runtime Third-Party Components

- **FFmpeg & FFprobe** — LGPL-2.1+ / GPL-3.0 (when compiled with `--enable-gpl` / `libx264`).
  https://ffmpeg.org/
  *Note: Windows release bundles redistribute unmodified FFmpeg binaries alongside Cutkel in `bin/`. Those binaries remain governed by their respective FFmpeg/x264 licenses.*
- **media_kit / libmpv** — MIT (Flutter wrapper) + LGPL/GPL (`libmpv` native build).
  https://github.com/media-kit/media-kit
- **sherpa-onnx & Piper Voice Models** — Apache-2.0 (`sherpa-onnx`), MIT (Piper models), GPL-3.0 (`espeak-ng` phonemizer used by Piper VITS models).
  https://github.com/k2-fsa/sherpa-onnx
- **archive** — BSD-3-Clause (pure-Dart `.tar.bz2` voice pack extraction).
- **Flutter & Dart SDK** — BSD-3-Clause.
- **flutter_riverpod** — MIT.
- **file_picker** — MIT.
- **path_provider / path / uuid** — BSD-3-Clause / MIT.
- **Inter & JetBrains Mono fonts** — SIL Open Font License 1.1 (bundled offline).

## Privacy Guarantee

Cutkel includes **zero** ads, watermarks, analytics, telemetry, login screens, stock libraries, templates, or cloud accounts. Video editing and speech synthesis run 100% offline on your device; internet access is used strictly when you explicitly tap Download on an optional voice pack.
