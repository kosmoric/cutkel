param(
  [string]$BuildDir = "c:\Cutkel\build\windows\x64\runner\Release",
  [string]$FfmpegSearchRoot = "D:\dev\ffmpeg"
)

$ErrorActionPreference = "Stop"

$ffmpeg = Get-ChildItem -Path $FfmpegSearchRoot -Recurse -Filter "ffmpeg.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
$ffprobe = Get-ChildItem -Path $FfmpegSearchRoot -Recurse -Filter "ffprobe.exe" -ErrorAction SilentlyContinue | Select-Object -First 1

if (-not $ffmpeg -or -not $ffprobe) {
  Write-Error "Could not find ffmpeg.exe and ffprobe.exe under $FfmpegSearchRoot"
}

$targetBin = Join-Path $BuildDir "bin"
New-Item -ItemType Directory -Force -Path $targetBin | Out-Null

Copy-Item $ffmpeg.FullName -Destination (Join-Path $targetBin "ffmpeg.exe") -Force
Copy-Item $ffprobe.FullName -Destination (Join-Path $targetBin "ffprobe.exe") -Force

Write-Host "Bundled FFmpeg binaries into $targetBin"
