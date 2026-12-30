#include <flutter/runtime_effect.glsl>

// Auto-populated by Flutter's ImageFilter.shader engine:
uniform vec2 uSize;
uniform sampler2D uTexture;

// DPI-independent, height-normalized visual effects uniforms matching FFmpeg:
// uRgbShiftPerH:  rgbSplit * (24.0 / 1080.0)  (matches rgbashift rh=+px, bh=-px, edge=smear)
// uGlowIntensity: glowIntensity in [0.0..1.0]
// uGlowRadiusPerH: bloom radius / 1080.0
uniform float uRgbShiftPerH;
uniform float uGlowIntensity;
uniform float uGlowRadiusPerH;

out vec4 fragColor;

vec3 sampleRgbSplit(vec2 uv, float aspectInv) {
  if (uRgbShiftPerH <= 0.00005) {
    return texture(uTexture, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
  }
  float dx = uRgbShiftPerH * aspectInv;
  // Positive FFmpeg rh shifts Red right (sample from x - dx); negative bh shifts Blue left (sample from x + dx).
  float r = texture(uTexture, clamp(vec2(uv.x - dx, uv.y), vec2(0.0), vec2(1.0))).r;
  float g = texture(uTexture, clamp(uv, vec2(0.0), vec2(1.0))).g;
  float b = texture(uTexture, clamp(vec2(uv.x + dx, uv.y), vec2(0.0), vec2(1.0))).b;
  return vec3(r, g, b);
}

// Highlight pre-pass matching FFmpeg `eq=brightness=-0.12:contrast=1.35`.
vec3 bloomHighlight(vec3 c) {
  return clamp((c - 0.5) * 1.35 + 0.5 - 0.12, vec3(0.0), vec3(1.0));
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 uv = FlutterFragCoord().xy / safeSize;
  float aspectInv = safeSize.y / safeSize.x;

  vec4 center = texture(uTexture, clamp(uv, vec2(0.0), vec2(1.0)));
  vec3 baseRgb = sampleRgbSplit(uv, aspectInv);

  if (uGlowIntensity > 0.001 && uGlowRadiusPerH > 0.0001) {
    vec2 rad = vec2(uGlowRadiusPerH * aspectInv, uGlowRadiusPerH);
    vec2 halfRad = rad * 0.5;

    // 13-tap circular Gaussian highlight bloom kernel (60fps safe on Impeller).
    vec3 acc = bloomHighlight(baseRgb) * 0.20;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2( halfRad.x, 0.0), vec2(0.0), vec2(1.0))).rgb) * 0.09;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(-halfRad.x, 0.0), vec2(0.0), vec2(1.0))).rgb) * 0.09;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(0.0,  halfRad.y), vec2(0.0), vec2(1.0))).rgb) * 0.09;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(0.0, -halfRad.y), vec2(0.0), vec2(1.0))).rgb) * 0.09;

    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2( rad.x, 0.0), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(-rad.x, 0.0), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(0.0,  rad.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(0.0, -rad.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;

    vec2 diag = rad * 0.7071;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2( diag.x,  diag.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(-diag.x,  diag.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2( diag.x, -diag.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;
    acc += bloomHighlight(texture(uTexture, clamp(uv + vec2(-diag.x, -diag.y), vec2(0.0), vec2(1.0))).rgb) * 0.055;

    // Screen blend matching FFmpeg `blend=all_mode=screen:all_opacity=<intensity>`.
    vec3 screened = 1.0 - (1.0 - baseRgb) * (1.0 - acc);
    baseRgb = mix(baseRgb, screened, clamp(uGlowIntensity, 0.0, 1.0));
  }

  fragColor = vec4(clamp(baseRgb, vec3(0.0), vec3(1.0)) * center.a, center.a);
}
