#version 130
#include "commonSettings.glsl"

// Entities (including the sleeping player model and its held item) must never
// receive plant/leaf sway. Without gbuffers_entities they fall back to
// gbuffers_textured, where a held plant/leaf block can tear/flicker.
#undef PLANT_SWAY
#define PLANT_SWAY OFF

attribute vec2 mc_Entity;
attribute vec3 mc_midTexCoord;
attribute vec4 at_midBlock;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform vec3 cameraPosition;
uniform vec3 shadowLightPosition;
uniform float frameTimeCounter;
uniform float rainStrength;
#ifdef IS_IRIS
uniform float thunderStrength;
uniform vec3 eyePosition;
#endif
#if defined(MC_RENDER_STAGE_HAND_SOLID) || defined(MC_RENDER_STAGE_TERRAIN_SOLID)
uniform int renderStage;
#endif

varying vec4 color;
varying vec3 world;
varying vec3 vert;
varying vec2 coord0;
varying vec2 coord1;
varying float id;
varying vec3 shadowPos;
varying vec3 vPos;
varying vec4 N;
varying float emissiveFlag;
varying float terrainFlag;

void main()
{
	emissiveFlag = at_midBlock.w;
    // Calculate vPos early for compatibility
    vPos = (gl_ModelViewMatrix * gl_Vertex).xyz;

    vec3 pos = vPos;
    pos = mat3(gbufferModelViewInverse) * pos + gbufferModelViewInverse[3].xyz;
    vert = (gl_ModelViewMatrix * gl_Vertex).xyz-(gl_NormalMatrix * gl_Normal)/32.;
    vert = mat3(gbufferModelViewInverse) * vert + gbufferModelViewInverse[3].xyz + cameraPosition;

    // Terrain is the only geometry that has a block render type (mc_Entity.y = +-1)
    // and the at_midBlock attribute. Entities / particles / text get neither (0).
    // at_midBlock was added in OptiFine 1.16.5 G8; on 1.14 and older it is zero
    // for every vertex, so midBlockValid tells us whether we can trust it.
    float midBlockValid = step(1e-6, dot(at_midBlock.xyz, at_midBlock.xyz));
    terrainFlag = max(
        step(0.5, abs(mc_Entity.y)),
        midBlockValid
    );

    // at_midBlock only exists on OptiFine 1.16.5 G8 and newer. Force the old
    // fallback below 1.16.5 even if some loader leaves junk in the attribute.
#if MC_VERSION >= 11605
    float useMidBlock = midBlockValid;
#else
    float useMidBlock = 0.0;
#endif

    // Held items are handled by gbuffers_hand now, but keep this guard for
    // loaders/programs that still route the hand through gbuffers_textured.
    bool isHandGeometry = false;
#ifdef MC_RENDER_STAGE_HAND_SOLID
    if (renderStage == MC_RENDER_STAGE_HAND_SOLID) {
        isHandGeometry = true;
    }
#ifdef MC_RENDER_STAGE_HAND_TRANSLUCENT
    if (renderStage == MC_RENDER_STAGE_HAND_TRANSLUCENT) {
        isHandGeometry = true;
    }
#endif
#endif

    // Plant/leaf sway is only valid for real terrain. The held item can be
    // rendered as part of the sleeping player model with a non-hand render
    // stage; without this gate the sway deforms it and it tears/flickers.
    bool isTerrainGeometry = true;
#ifdef MC_RENDER_STAGE_TERRAIN_SOLID
    isTerrainGeometry = (renderStage == MC_RENDER_STAGE_TERRAIN_SOLID);
#ifdef MC_RENDER_STAGE_TERRAIN_CUTOUT
    isTerrainGeometry = isTerrainGeometry || (renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT);
#endif
#ifdef MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED
    isTerrainGeometry = isTerrainGeometry || (renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED);
#endif
#endif

#if PLANT_SWAY == 1
    // Rain and thunder make the wind stronger.
    float weatherBoost = 1.0 + rainStrength;
#ifdef IS_IRIS
    weatherBoost += thunderStrength * 0.6;
#endif

    // Player position for the grass interaction, in the same camera-relative
    // space as pos/blockCenter. eyePosition is the player head, so subtract the
    // approximate eye height to get the feet.
    vec3 playerWorld = cameraPosition;
#ifdef IS_IRIS
    playerWorld = eyePosition;
#endif
    vec3 playerPosRel = playerWorld - cameraPosition
        - vec3(0.0, PLAYER_EYE_HEIGHT, 0.0);

    // block.2 in block.properties groups the plants (grass, flowers, crops,
    // saplings, seagrass, sugar cane, ...). They are rotated around the bottom
    // centre of their block.
    if (isTerrainGeometry && !isHandGeometry && terrainFlag >= 0.5 && abs(mc_Entity.x - 2.0) < 0.5) {
        float heightFactor;
        vec3 blockCenter;

        if (useMidBlock > 0.5) {
            // Normal path: at_midBlock gives the complete offset to the block
            // centre in 1/64 blocks, so the base is pinned and the top rotates.
            heightFactor = clamp(0.5 - at_midBlock.y / 64.0, 0.0, 1.0);
            blockCenter = pos + at_midBlock.xyz / 64.0;
        } else {
            // 1.14/1.15: no at_midBlock. Terrain vertices are chunk-local
            // (gl_Vertex in 0..16), and gl_ModelViewMatrix[3] is the chunk
            // origin in view space. Reconstruct the block centre from those
            // instead of using pos + cameraPosition, whose fractional camera
            // offset can make the two sides of a cross land in different
            // blocks and turn the rotation into translation/shear.
            vec3 modelOriginRel =
                mat3(gbufferModelViewInverse) * gl_ModelViewMatrix[3].xyz
                + gbufferModelViewInverse[3].xyz;

            vec3 localPos = gl_Vertex.xyz;
            vec3 localBlock = floor(localPos);

            // Top/bottom from the texture. If mc_midTexCoord is available,
            // compare in the texture-matrix (sampling) space so a flipped V
            // axis does not invert top and bottom. If it is zero/unbound, the
            // vanilla top is V=0.
            float isTop;
            if (abs(mc_midTexCoord.t) > 1e-5) {
                vec2 texT = (gl_TextureMatrix[0] * gl_MultiTexCoord0).st;
                vec2 midT = (gl_TextureMatrix[0] * vec4(mc_midTexCoord, 1.0)).st;
                isTop = step(texT.t, midT.t);
            } else {
                isTop = step(gl_MultiTexCoord0.t, 0.0);
            }
            float localY = fract(localPos.y);

            // Full-height plants have the top vertex exactly on a block
            // boundary, where fract() is 0; shorter crops keep their real
            // height (0.25/0.5/0.75).
            heightFactor = isTop * ((localY < 0.02) ? 1.0 : localY);

            blockCenter = modelOriginRel + vec3(
                localBlock.x + 0.5,
                localPos.y - heightFactor + 0.5,
                localBlock.z + 0.5
            );
        }

        pos = rotatePlantAroundBase(
            pos, heightFactor, blockCenter, cameraPosition, frameTimeCounter,
            weatherBoost, playerPosRel
        );
    } else if (isTerrainGeometry && !isHandGeometry && terrainFlag >= 0.5 && abs(mc_Entity.x - 7.0) < 0.5) {
        // Leaves are full cube models: move the whole block by the wind field
        // sampled at the block centre. On 1.16 and older there is no
        // at_midBlock, so blockCenter falls back to the vertex itself; the
        // wind field is low-frequency, so the cube only gets a small amount of
        // shear, but the leaves still sway instead of staying frozen.
        vec3 blockCenter = pos + at_midBlock.xyz / 64.0;
        pos += getPlantSwayOffset(
            blockCenter, cameraPosition, 1.0, frameTimeCounter, weatherBoost
        );
    }
#endif

    // Calculate distance from camera for distance-based effects
    float distanceFromCamera = length(pos);

    float c = fract(pos.y+cameraPosition.y);
    c *= min(10.-c/.1,1.);

    float water = float(mc_Entity.x==1.);

    // Calculate shadow coordinates (from the swayed position, so the shadow
    // lookup follows the displaced vertex)
    vec3 sWorld = vec3(shadowModelView * vec4(pos, 1.0));
	vec3 sClip = vec3(shadowProjection * vec4(sWorld, 1.0));

	// Apply distortion BEFORE other transformations
	sClip.xyz = distortShadow(sClip.xyz);
    shadowPos = sClip * 0.5 + 0.5;

    // Calculate normal for directional lighting
    N.xyz = normalize(gl_NormalMatrix * gl_Normal);
    N.a = (mc_Entity.x == 1) ? 1.0 : 0.0; // Water flag

    gl_Position = gl_ProjectionMatrix * gbufferModelView * vec4(pos,1);
    gl_FogFragCoord = length(pos);

    color = gl_Color;
    world = pos; // Keep using distorted position
    coord0 = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    coord1 = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    id = mc_Entity.x;
}
