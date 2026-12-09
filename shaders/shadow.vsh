#version 130
#include "commonSettings.glsl"

#define LIGHT_DIRECTION_OFFSET 0.04 //[0.00 0.01 0.02 0.03 0.04 0.05 0.06 0.07 0.08 0.09 0.1]

attribute vec2 mc_Entity;
attribute vec3 mc_midTexCoord;
attribute vec4 at_midBlock;

uniform vec3 shadowLightPosition;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;
#ifdef IS_IRIS
uniform float thunderStrength;
uniform vec3 eyePosition;
#endif
#ifdef MC_RENDER_STAGE_TERRAIN_SOLID
uniform int renderStage;
#endif

out vec2 uv0;

void main() {
    uv0 = gl_MultiTexCoord0.xy;

    vec4 worldPos = gl_Vertex;

#if PLANT_SWAY == 1
    // Rain and thunder make the wind stronger.
    float weatherBoost = 1.0 + rainStrength;
#ifdef IS_IRIS
    weatherBoost += thunderStrength * 0.6;
#endif

    // at_midBlock was added in OptiFine 1.16.5 G8. On 1.14 and older it is
    // zero for every vertex; fall back to a block base reconstructed from the
    // world position and the texture.
    float midBlockValid = step(1e-6, dot(at_midBlock.xyz, at_midBlock.xyz));

#if MC_VERSION >= 11605
    float useMidBlock = midBlockValid;
#else
    float useMidBlock = 0.0;
#endif

    // Only real terrain gets plant/leaf sway. This keeps the sleeping player
    // model's held item from being deformed when it is rendered in the shadow
    // pass with a non-hand render stage.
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

    // Player feet position relative to the camera, same space as worldPos.
    vec3 playerWorld = cameraPosition;
#ifdef IS_IRIS
    playerWorld = eyePosition;
#endif
    vec3 playerPosRel = playerWorld - cameraPosition
        - vec3(0.0, PLAYER_EYE_HEIGHT, 0.0);

    // Same wind field as gbuffers_textured.vsh, so the shadow map is rendered
    // from the swaying plants and leaves too. mc_Entity / at_midBlock are only
    // provided for terrain; the render-type test keeps entities out.
    if (isTerrainGeometry && abs(mc_Entity.x - 2.0) < 0.5 && abs(mc_Entity.y) > 0.5) {
        float heightFactor;
        vec3 blockCenter;

        if (useMidBlock > 0.5) {
            heightFactor = clamp(0.5 - at_midBlock.y / 64.0, 0.0, 1.0);
            blockCenter = worldPos.xyz + at_midBlock.xyz / 64.0;
        } else {
            // Shadow gl_Vertex is world-space. Rebuild the plant block base
            // from the world position and use the texture V for top/bottom.
            // Same texture-space top/bottom test as gbuffers_textured.vsh.
            float isTop;
            if (abs(mc_midTexCoord.t) > 1e-5) {
                vec2 texT = (gl_TextureMatrix[0] * gl_MultiTexCoord0).st;
                vec2 midT = (gl_TextureMatrix[0] * vec4(mc_midTexCoord, 1.0)).st;
                isTop = step(texT.t, midT.t);
            } else {
                isTop = step(gl_MultiTexCoord0.t, 0.0);
            }
            float localY = fract(worldPos.y);
            heightFactor = isTop * ((localY < 0.02) ? 1.0 : localY);

            vec3 blockBase = vec3(
                floor(worldPos.x),
                worldPos.y - heightFactor,
                floor(worldPos.z)
            );
            blockCenter = blockBase + vec3(0.5);
        }

        worldPos.xyz = rotatePlantAroundBase(
            worldPos.xyz, heightFactor, blockCenter, cameraPosition,
            frameTimeCounter, weatherBoost, playerPosRel
        );
    } else if (isTerrainGeometry && abs(mc_Entity.x - 7.0) < 0.5 && abs(mc_Entity.y) > 0.5) {
        // Leaves: whole-block translation, sampled at the block centre. On
        // 1.16 and older at_midBlock is zero, so this falls back to a
        // per-vertex sample; the wind is smooth enough that the cube only
        // shears slightly, and the leaves still sway.
        vec3 blockCenter = worldPos.xyz + at_midBlock.xyz / 64.0;
        worldPos.xyz += getPlantSwayOffset(
            blockCenter, cameraPosition, 1.0, frameTimeCounter, weatherBoost
        );
    }
#endif

    vec3 lightDir = normalize(shadowLightPosition);
    worldPos.xyz -= lightDir * LIGHT_DIRECTION_OFFSET;

	gl_Position = gl_ModelViewProjectionMatrix * worldPos;

	// Apply distortion immediately after transformation
	gl_Position.xyz = distortShadow(gl_Position.xyz);

	// Then apply the Iris corrections
	gl_Position.xy /= mix(1.0, length(gl_Position.xy), 0.85);

}
