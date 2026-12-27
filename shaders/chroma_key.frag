#include <flutter/runtime_effect.glsl>

// Auto-populated by Flutter's ImageFilter.shader engine:
uniform vec2 uSize;
uniform sampler2D uTexture;

// Chroma key uniforms matching FFmpeg colorkey=0xRRGGBB:similarity:blend:
uniform vec3 uKeyColor;
uniform float uSimilarity;
uniform float uBlend;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  vec4 src = texture(uTexture, uv);

  // Un-premultiply RGB before color distance calculation.
  vec3 rgb = src.a > 0.0001 ? (src.rgb / src.a) : src.rgb;

  // Normalized Euclidean RGB distance in [0..1] matching FFmpeg colorkey.
  float dist = length(rgb - uKeyColor) / 1.7320508;

  float keyAlpha;
  if (uBlend > 0.0001) {
    keyAlpha = smoothstep(uSimilarity, uSimilarity + uBlend, dist);
  } else {
    keyAlpha = step(uSimilarity, dist);
  }

  float finalAlpha = src.a * keyAlpha;
  fragColor = vec4(rgb * finalAlpha, finalAlpha);
}
