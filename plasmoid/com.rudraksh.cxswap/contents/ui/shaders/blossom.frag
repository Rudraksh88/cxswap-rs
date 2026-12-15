#version 440
// The Blossom as an iris, and the bot it opens into. Masks drawn by
// BlossomLogo.qml (all turn with the mark except the eyes):
//   sil      - the shared silhouette (the Blossom's outline = the Dots outline)
//   inner    - the Dots ring's inner contour; holes only cut inside it, so the
//              rim stays solid while the aperture opens
//   holes    - the centre hexagon (the aperture), the six slots between the
//              blades, and a ring-shaped aperture grown late
//   fillMask - the bot's face, flooding the open ring from the centre; once
//              it is all in (fillFull) the mask is not read, so a hairline
//              crack the curve renderer leaves at icon sizes can't show
//   eyes     - the bot's eyes, cut out of everything
// ink = sil * max(1 - holes * inner, fill * fillOpacity) * (1 - eyes)
// and `cut` (uv centre xy, radius z, edge softness w) knocks a round hole
// through everything, for a status badge sitting over the mark
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 tint;
    float fillOpacity;
    float fillFull;
    vec4 cut;
};
layout(binding = 1) uniform sampler2D sil;
layout(binding = 2) uniform sampler2D inner;
layout(binding = 3) uniform sampler2D holes;
layout(binding = 4) uniform sampler2D fillMask;
layout(binding = 5) uniform sampler2D eyes;

void main() {
    vec2 uv = qt_TexCoord0;
    float s = texture(sil, uv).a;
    float i = texture(inner, uv).a;
    float h = texture(holes, uv).a;
    float f = fillFull > 0.5 ? 1.0 : texture(fillMask, uv).a;
    float e = texture(eyes, uv).a;
    float a = s * max(1.0 - h * i, f * fillOpacity) * (1.0 - e);
    if (cut.z > 0.0)
        a *= smoothstep(cut.z, cut.z + cut.w, distance(uv, cut.xy));
    fragColor = vec4(tint.rgb, 1.0) * tint.a * a * qt_Opacity;
}
