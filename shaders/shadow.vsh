#version 130
#include "commonSettings.glsl"

#define LIGHT_DIRECTION_OFFSET 0.04 //[0.00 0.01 0.02 0.03 0.04 0.05 0.06 0.07 0.08 0.09 0.1]

attribute vec2 mc_Entity;
attribute vec4 at_midBlock;

uniform vec3 shadowLightPosition;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;
#ifdef IS_IRIS
uniform float thunderStrength;
uniform vec3 eyePosition;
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
    if (abs(mc_Entity.x - 2.0) < 0.5 && abs(mc_Entity.y) > 0.5) {
        float heightFactor = clamp(0.5 - at_midBlock.y / 64.0, 0.0, 1.0);
        vec3 blockCenter = worldPos.xyz + at_midBlock.xyz / 64.0;
        worldPos.xyz = rotatePlantAroundBase(
            worldPos.xyz, heightFactor, blockCenter, cameraPosition,
            frameTimeCounter, weatherBoost, playerPosRel
        );
    } else if (abs(mc_Entity.x - 7.0) < 0.5 && abs(mc_Entity.y) > 0.5) {
        // Leaves: whole-block translation, sampled at the block centre, so the
        // shadow matches the cube that is actually drawn in the main pass.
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
