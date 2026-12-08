#version 120

// ---------------------------------------------------------------------------
// Water refraction pass.
//
// With WATER_REFLECTIONS ON the water surface shows the underwater scene
// through a wavy screen-space UV lookup instead of any reflection:
//
//   1. gbuffers_water.fsh writes the water face normal + mask to colortex2 for
//      every water face (top, side and bottom).
//   2. deferred.fsh snapshots the opaque scene (including the lake bed) into
//      colortex3 before the translucent pass.
//   3. This pass offsets the screen UV with a procedural wave and samples the
//      opaque snapshot there, so the bottom behind the water appears wavy.
//
// A Fresnel term controls how much of the distorted bed is visible. The water
// stays transparent everywhere; looking across the water only makes it a little
// less transparent than looking straight down:
//   NoV ~ 1 (straight down): transmission ~0.94
//   NoV ~ 0.2 (across):      transmission ~0.75
//   NoV ~ 0.0 (grazing):     transmission ~0.60
//
// There is no screen-space reflection and no sky reflection.
// ---------------------------------------------------------------------------

#include "commonSettings.glsl"

uniform sampler2D colortex0; // scene colour (opaque + blended water)
uniform sampler2D colortex2; // water face normal (rgb) + mask (a)
uniform sampler2D colortex3; // opaque scene snapshot, includes the lake bed

uniform sampler2D depthtex0; // all geometry (water surface included)
uniform sampler2D depthtex1; // no translucent geometry, hand included
uniform sampler2D depthtex2; // no translucent geometry, no hand

uniform mat4 gbufferModelView;
uniform mat4 gbufferProjectionInverse;

uniform float frameTimeCounter;
uniform float viewWidth;
uniform float viewHeight;

varying vec2 texcoord;

vec3 viewFromDepth(vec2 uv, float depth) {
    vec4 clip = vec4(uv * 2.0 - 1.0, depth * 2.0 - 1.0, 1.0);
    vec4 view = gbufferProjectionInverse * clip;
    return view.xyz / view.w;
}

void main() {
    vec4 color = texture2D(colortex0, texcoord);

#if WATER_REFLECTIONS == 1 && PAPER_WORLD == 0 && MC_VERSION >= 10809
    vec4 waterData = texture2D(colortex2, texcoord);

    if (waterData.a > 0.5) {
        // The hand is rendered after the water and does not write colortex2, so
        // the mask behind it is stale. depthtex1 contains the hand, depthtex2
        // does not; when they differ, skip this pixel.
        float handHere = texture2D(depthtex1, texcoord).r;
        float noHandHere = texture2D(depthtex2, texcoord).r;

        if (handHere >= noHandHere - 1e-6) {
            float waterDepth = texture2D(depthtex0, texcoord).r;

            if (waterDepth < 1.0) {
                vec3 viewPos = viewFromDepth(texcoord, waterDepth);
                vec3 viewDir = normalize(viewPos);

                vec3 nWorld = normalize(waterData.xyz * 2.0 - 1.0);
                vec3 nView = normalize(mat3(gbufferModelView) * nWorld);

                // Schlick's Fresnel term for water (F0 = 0.02).
                float NoV = clamp(dot(nView, -viewDir), 0.0, 1.0);
                float fresnel = 0.02 + 0.98 * pow(1.0 - NoV, 5.0);

                // Water is transparent everywhere. Fresnel only removes a part
                // of the transparency at grazing angles: 0.94 when looking down,
                // 0.60 at the horizon. It never becomes an opaque mirror.
                float transmission = clamp(0.95 - fresnel * 0.6, 0.60, 0.95);

                // Procedural screen-space wave. It does not depend on the face
                // orientation, so top, side and bottom water faces all get the
                // same distortion.
                float t = frameTimeCounter;
                vec2 aspect = vec2(viewWidth / viewHeight, 1.0);
                vec2 p = texcoord * aspect * 10.0;

                float w1 = sin(p.y * 2.1 + t * 1.7);
                float w2 = sin(p.x * 2.7 - t * 1.3 + 1.7);
                float w3 = sin((p.x + p.y) * 1.3 + t * 0.9);

                vec2 wave = vec2(w1 + 0.45 * w3, w2 + 0.45 * w3);
                vec2 offset = wave * (WATER_UV_DISTORTION * 0.06);

                float offsetLength = length(offset);
                if (offsetLength > 0.03) {
                    offset *= 0.03 / offsetLength;
                }

                vec2 uv = clamp(texcoord + offset, vec2(0.001), vec2(0.999));

                // Only sample a real opaque surface behind the water. If the
                // offset lands on the shore / on another water face / on the
                // sky, fall back to the undistorted pixel; if even that has no
                // opaque scene behind, keep the water-surface colour instead of
                // painting the sky into the water.
                float sampledMask = texture2D(colortex2, uv).a;
                float refractedDepth = texture2D(depthtex2, uv).r;

                if (sampledMask < 0.5 ||
                    refractedDepth < waterDepth ||
                    refractedDepth >= 1.0) {
                    uv = texcoord;
                    refractedDepth = texture2D(depthtex2, uv).r;

                    if (refractedDepth < waterDepth ||
                        refractedDepth >= 1.0) {
                        // Nothing opaque behind this water face.
                        // Horizontal faces (top / underside): keep the water
                        // surface colour instead of painting the sky into the
                        // water. Vertical faces (waterfall sides): the water is
                        // transparent, so the sky behind it is fine.
                        if (abs(nWorld.y) > 0.5) {
                            transmission = 0.0;
                        }
                    }
                }

                vec3 bottom = texture2D(colortex3, uv).rgb;

                // A slight blue tint so the distorted bottom still reads as
                // water rather than dry sand.
                bottom *= vec3(0.85, 0.94, 1.05);

                color.rgb = mix(color.rgb, bottom, transmission);
            }
        }
    }
#endif

    gl_FragData[0] = color;
}

/* RENDERTARGETS:0 */
