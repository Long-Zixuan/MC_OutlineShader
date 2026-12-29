#version 130
#include "commonSettings.glsl"

// Water-specific shadow settings
#define WATER_SHADOW_BIAS_MULTIPLIER 0.2 // Increase shadow bias for water [0.0 0.1 0.2 0.3 0.4 0.5]
#define WATER_PCF_SAMPLES 8 // Reduced PCF samples for water to improve performance [8 16 32 64]
#define WATER_SHADOW_SOFTNESS 0.5 // Reduced shadow softness for water [0.0 0.25 0.5 0.75 1.0]

uniform sampler2D noisetex;
uniform sampler2D texture;
uniform sampler2D lightmap;
uniform sampler2D depthtex0;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;  
uniform mat4 shadowModelViewInverse;
uniform mat4 shadowProjectionInverse;
uniform vec4 entityColor;
uniform vec3 shadowLightPosition;
uniform vec3 skyColor;
uniform float sunAngle;
uniform vec3 cameraPosition;
uniform ivec2 atlasSize;
uniform float blindness;
uniform int isEyeInWater;
uniform vec2 texelSize;
uniform float viewWidth;
uniform float viewHeight;
uniform sampler2D shadowcolor0;
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform float frameTimeCounter;
uniform float rainStrength;
uniform vec3 upPosition;
uniform vec3 fogColor;
uniform float far;

varying vec4 color;
varying vec3 shadowPos;
varying vec3 world;
varying vec3 vert;
varying vec2 coord0;
varying vec2 coord1;
varying float id;
varying vec3 vPos;
varying vec4 N;
varying float terrainFlag;

uniform sampler2D gaux3; //Cel Ramp
uniform sampler2D gaux4; //Toon Ramp

#if CEL == ON
#define ramptex gaux3
#else
#define ramptex gaux4
#endif

// Shadow sampling arrays - using reduced set for water
const vec2 offsets[32] = vec2[32](
    vec2(-0.04117257, -0.1597612),
    vec2(0.06731031, -0.4353096),
    vec2(-0.206701, -0.4089882),
    vec2(0.1857469, -0.2327659),
    vec2(-0.2757695, -0.159873),
    vec2(-0.2301117, 0.1232693),
    vec2(0.05028719, 0.1034883),
    vec2(0.236303, 0.03379251),
    vec2(0.1467563, 0.364028),
    vec2(0.516759, 0.2052845),
    vec2(0.2962668, 0.2430771),
    vec2(0.3650614, -0.1689287),
    vec2(0.5764466, -0.07092822),
    vec2(-0.5563748, -0.4662297),
    vec2(-0.3765517, -0.5552908),
    vec2(-0.4642121, -0.157941),
    vec2(-0.2322291, -0.7013807),
    vec2(-0.05415121, -0.6379291),
    vec2(-0.7140947, -0.6341782),
    vec2(-0.4819134, -0.7250231),
    vec2(-0.7627537, -0.3445934),
    vec2(-0.7032605, -0.13733),
    vec2(0.8593938, 0.3171682),
    vec2(0.5223953, 0.5575764),
    vec2(0.7710021, 0.1543127),
    vec2(0.6919019, 0.4536686),
    vec2(0.3192437, 0.4512939),
    vec2(0.1861187, 0.595188),
    vec2(0.6516209, -0.3997115),
    vec2(0.8065675, -0.1330092),
    vec2(0.3163648, 0.7357415),
    vec2(0.5485036, 0.8288581)
);

#define rot2D(r) mat2(cos(r), sin(r), -sin(r), cos(r))

// Water-specific PCF shadow sampling with reduced samples and increased bias
float sWaterPCF(sampler2D sTex, vec3 sSPos, float bRad){
    float sMap = 0.0;
    float bNoise = texture2D(noisetex, gl_FragCoord.xy / vec2(noiseTextureResolution)).r;
    int samples = min(WATER_PCF_SAMPLES, PCF_SAMPLE);
    for(int i = 0; i < samples; i++){
        sMap += step(sSPos.z, texture2D(sTex, sSPos.xy + (rot2D(bNoise * 6.28318531) * offsets[i] * bRad * WATER_SHADOW_SOFTNESS)).r);
    }
    return sMap / float(samples);
}

// Simple texture outline detection with very small sampling to (attempt to) avoid block edges LEGACY FUNCTION
float getTEXTURETextureOutline(vec2 texCoord, vec4 originalColor) {
    vec2 res = vec2(textureSize(texture,0));
    vec2 texelSize = (1.0 / res) * OUTLINE_THICKNESS;
    
    // Use much smaller sampling - only 1-2 pixels to stay within texture boundaries
    texelSize *= 0.3;
    
    // Sample surrounding pixels
    vec4 colorRight = texture2D(texture, texCoord + vec2(texelSize.x, 0.0));
    vec4 colorDown = texture2D(texture, texCoord + vec2(0.0, texelSize.y));
    vec4 colorLeft = texture2D(texture, texCoord - vec2(texelSize.x, 0.0));
    vec4 colorUp = texture2D(texture, texCoord - vec2(0.0, texelSize.y));
    
    // Calculate color differences
    float diffRight = length(originalColor.rgb - colorRight.rgb);
    float diffDown = length(originalColor.rgb - colorDown.rgb);
    float diffLeft = length(originalColor.rgb - colorLeft.rgb);
    float diffUp = length(originalColor.rgb - colorUp.rgb);
    
    float maxDiff = max(max(diffRight, diffDown), max(diffLeft, diffUp));
    
    // Make it dramatic but keep the smooth gradations
    return clamp(maxDiff * 4.0, 0.0, 1.0);
}

/* RENDERTARGETS:0,4,2 */
void main()
{
    vec3 dir = normalize((gbufferModelViewInverse * vec4(shadowLightPosition,0)).xyz);
    float flip = clamp(dir.y/.1,-1.,1.); dir *= flip;
    vec3 norm = normalize(cross(dFdx(world),dFdy(world)));
    float lambert = (id>1.5)?pow(dir.y*.5+.5,2):pow(dot(norm,dir)*0.5+0.5,2);

    // Calculate basic sun reflection first
    float sun = exp((dot(reflect(normalize(world),norm),dir)-1.)*15.*(1.5-.5*flip));

    // Fog calculation (from working implementation)
    float zSky = clamp(dot(normalize(vPos), normalize(upPosition)), 0.0, 1.0);
    vec3 skyFog = mix(fogColor, skyColor, zSky);
	
    
    // Original texture sampling with optional voronoi distortion
    vec2 res = vec2(textureSize(texture,0));
    vec4 col;
    
    // Declare voronoi variables once at the top level

    // Standard texture sampling without distortion
    col = texture2D(texture, coord0);
    vec4 originCol = col;

    // Apply vertex color
    col.rgb *= color.rgb;

#if ENABLE_SHADOWS == 1
    // Same oldLighting compensation as in gbuffers_textured.fsh: `oldLighting=true` leaves
    // vanilla's per-face brightness in gl_Color on terrain, while the stylised lighting
    // below computes its own directional term - so the vanilla factor is divided back out
    // here instead of being applied twice. Kept inside the shadow option so the water look
    // without shadows stays the same.
    if (terrainFlag >= 0.5) {
        vec3 nWorld = mat3(gbufferModelViewInverse) * N.xyz;
        col.rgb /= vanillaFaceShade(nWorld);
    }
#endif

    // gl_Color.a must reach the output alpha. The most visible case is the vanilla
    // entity shadow (the "misc/shadow.png" blob drawn under every entity as a
    // translucent quad, which lands in this program because it is translucent):
    // vanilla's rendertype_entity_shadow does
    //     fragColor = vec4(0, 0, 0, texture.a * vertexColor.a);
    // and that vertexColor.a is the light dependent shadow density (strong in the
    // dark, faint in daylight). Dropping it left alpha = texture.a only, so the
    // whole blob rendered fully opaque - a pitch black hole on the ground instead
    // of a soft shadow. It also keeps alpha-tinted translucent entity parts
    // (slime, ghast, ...) and stained glass fading like vanilla.
    col.a *= color.a;

    // WATER-SPECIFIC SHADOW CALCULATION
    vec3 sLight = vec3(1.0);
	float shadowFactor = 1.0; // Add this to track shadow strength
	#if ENABLE_SHADOWS == 1
        #if SHADOW_DISTANCE == -1 //-1 mean auto
        float shadowDist = far;
        #else
        float shadowDist = SHADOW_DISTANCE;
        #endif
		if(length(world) < shadowDist){
			vec3 sWorld = vec3(shadowModelView * vec4(world, 1.0));
			vec3 sClip = vec3(shadowProjection * vec4(sWorld, 1.0));

			// Apply distortion to shadow coordinates
			sClip.xyz = distortShadow(sClip.xyz);

			// Water-specific shadow bias calculation - increased bias to prevent banding
			float sBias = 0.0;
			switch(shadowMapResolution){
				case 2048: sBias = 0.0039296875 * WATER_SHADOW_BIAS_MULTIPLIER; break;
				case 4096: sBias = 0.002953125 * WATER_SHADOW_BIAS_MULTIPLIER; break;
				case 8192: sBias = 0.002220703125 * WATER_SHADOW_BIAS_MULTIPLIER; break;
				default: sBias = 0.00480625 * WATER_SHADOW_BIAS_MULTIPLIER;
			}

			float dist = mix(1.0, length(sClip.xy), 0.85);
			sClip.xy /= dist;
			sClip.z -= (dist * dist * sBias) / clamp(dot(normalize(shadowLightPosition), normalize(upPosition)), 0.0, 1.0);
			
			// Modified normal-based bias for water
			float ndotl = max(dot(normalize(N.xyz), normalize(shadowLightPosition)), 0.1); // Increased minimum
			float finalBias = sBias * (1.0 / ndotl) * (dist * 0.3); // Reduced multiplier for water
			sClip.z -= finalBias;
			
			// Additional bias for water to account for wave distortion
			sClip.z -= sBias * 0.5;
			
			vec3 sSPos = sClip.xyz * 0.5 + 0.5;

			// Water-specific shadow sampling with reduced PCF
			#if SOFT_SHADOWS == 1
				float bRad = PCF_BLUR_RADIUS / shadowMapResolution;
				float sMap0 = sWaterPCF(shadowtex0, sSPos, bRad);
				float sMap1 = sWaterPCF(shadowtex1, sSPos, bRad);
			#else
				float sMap0 = step(sSPos.z, texture2D(shadowtex0, sSPos.xy).r);
				float sMap1 = step(sSPos.z, texture2D(shadowtex1, sSPos.xy).r);
			#endif

			// Calculate shadow factor for sun glare modulation
			shadowFactor = (sMap1 + sMap0) * 0.5;

			// Colored shadows for water
			#if COLORED_SHADOWS == 1
				vec4 sMapC = texture2D(shadowcolor0, sSPos.xy);
				sLight = mix(sLight, sMapC.rgb, sqrt(sMapC.a * 2.0)) * (sMap1 - sMap0);
				sLight += sMap0;
			#else
				sLight = vec3(sMap1 + sMap0) * 0.5;
			#endif
		}
	#endif

	// Apply shadow-aware sun glare. When the water refraction effect is on, the
	// composite pass draws the sun/moon glint instead; disable this broad glare
	// so the two do not double up.
#if WATER_REFLECTIONS == 1
    vec4 shine = vec4(0.0);
#else
    vec4 shine = vec4(vec3(sun)*flip*flip,0)*Shininess*step(.9,id)*step(id,1.1) * shadowFactor;
#endif
	
	// LIGHTING CALCULATION
	float sBright = mix(SHADOW_BRIGHTNESS, 1.0, rainStrength);
	float lVis = texture2D(lightmap, vec2(0.0, coord1.y)).r;

    #if defined(IS_ARKE) || (MC_VERSION < 11700) //基岩版整体管线更类似1.16的，使用用1.16的逻辑
        #if ENABLE_SHADOWS == 1
            vec3 lMapFull = texture2D(lightmap, vec2(coord1.x, coord1.y)).rgb;
            vec3 lMapAmbient = texture2D(lightmap, vec2(0.0, coord1.y)).rgb;
        #else
            vec3 lMapFull = texture2D(lightmap, vec2(coord1.x, coord1.y * sBright)).rgb;
            vec3 lMapAmbient = texture2D(lightmap, vec2(0.0, coord1.y * sBright)).rgb;
        #endif
    #else
	// Sample the light map at the FULL block light coordinate and at zero block
	// light; the difference is the block light (torch, lantern, ...) contribution.
	vec3 lMapFull = texture2D(lightmap, vec2(coord1.x, coord1.y * sBright)).rgb;
	vec3 lMapAmbient = texture2D(lightmap, vec2(0.0, coord1.y * sBright)).rgb;
    #endif
	vec3 blockLightContribution = max(vec3(0.0), lMapFull - lMapAmbient);

	// How much of the sun reaches this face: 0 = sunlit, 1 = in shadow / facing away.
	float shadowAmount = clamp(1.0 - dot(sLight, vec3(1.0 / 3.0)), 0.0, 1.0);

	// Sky light and block light are kept apart, exactly like in gbuffers_textured.fsh:
	// the sun terms below must not dim torches on faces the sun does not reach.
	// gl_Color.a is deliberately not used here either - without "separateAo" the AO
	// is already in gl_Color.rgb, and for non-terrain geometry a is a tint alpha
	// that can be 0.0 (see the detailed comment in gbuffers_textured.fsh).
    #if defined(IS_ARKE) || (MC_VERSION < 11700)  //基岩版整体管线更类似1.16的，使用用1.16的逻辑
        #if ENABLE_SHADOWS == 1
            vec3 skyLight = lMapAmbient * mix(sBright, 1.0, clamp(dot(sLight, vec3(0.5)), 0.0, 1.0));
        #else
            vec3 skyLight = lMapAmbient;
        #endif
    #else
	vec3 skyLight = lMapAmbient;
    #endif
	vec3 blockLight = blockLightContribution
		* (BLOCK_LIGHT_INTENSITY * mix(1.0, BLOCK_LIGHT_SHADOW_BOOST, shadowAmount));

	sBright += (1.0 - lVis) * (1.0 - sBright);
	skyLight += sLight * (1.0 - sBright);

    #if CEL == 1
        // Cel shading ramps the light into flat bands; the block light share is split
        // back out so the sun terms below cannot dim torches (see gbuffers_textured.fsh).
        vec3 totalLight = skyLight + blockLight;
        vec3 ramped = vec3(texture2D(ramptex, vec2(min(0.9999, totalLight.r), 0.5)).a * 1.2);
        float blockShare = clamp(blockLight.r / max(totalLight.r, 1e-4), 0.0, 1.0);
        blockLight = ramped * blockShare;
        skyLight = ramped - blockLight;
    #endif
    
    // Apply lighting, biome colors, and other effects
    #if ENABLE_DIRECTIONAL_LIGHTING == 1
        vec3 lambertCol = texture2D(ramptex,vec2(lambert, 0.5)).rgb;
        #if ENABLE_SHADOWS == 1
            // Warm only the direct-sun part; the skyColor ambient term stays cool.
            // getSunlightTint() is white at night (sunAngle >= 0.5).
            lambertCol *= getSunlightTint(sunAngle);
        #endif
        vec3 shad = ((skyColor*.5+.2) * (vec3(1) - lambertCol) + lambertCol) * skyLight + blockLight;
    #else
        #if ENABLE_SHADOWS == 1
            vec3 shad = getSunlightTint(sunAngle) * skyLight + blockLight;
        #else
            vec3 shad = vec3(1) * skyLight + blockLight;
        #endif
    #endif
    
    col *= vec4(shad*(1.-blindness),1) + shine;

    // Apply entity color
    col.rgb = mix(col.rgb,entityColor.rgb,entityColor.a);

    // Apply fog
    float farDist = far;
    float fogDist = clamp(length(world) / farDist, 0.0, 1.0);
        fogDist = (isEyeInWater == 1) ? fogDist : pow(fogDist, 3.0);
    col.rgb = mix(col.rgb, skyFog, fogDist);

    // ------------------------------------------------------------------
    // Water refraction data for composite.fsh
    // ------------------------------------------------------------------
    // colortex2.rgb = water face normal in world space (encoded 0..1)
    // colortex2.a   = 1 for every water face (top, side and bottom)
    // The normal is the geometric face normal, flipped to face the camera, so
    // the Fresnel term is valid on top, side and bottom faces alike. The UV
    // distortion itself is procedural in composite.fsh and does not depend on
    // the face orientation.
    vec4 waterData = vec4(0.0);
    #if WATER_REFLECTIONS == 1 && MC_VERSION >= 10809
        float isWater = (id > 0.5 && id < 1.5) ? 1.0 : 0.0;

        if (isWater > 0.5) {
            vec3 nWorld = cross(dFdx(world), dFdy(world));
            float nLen = length(nWorld);
            nWorld = (nLen > 1e-8) ? nWorld / nLen : vec3(0.0, 1.0, 0.0);

            // Water is single-sided; make the normal face the camera so the
            // Fresnel term is valid on top, side and bottom faces. When seen
            // from below, this points the normal down instead of up.
            vec3 toCamera = (length(world) > 1e-5)
                ? -normalize(world)
                : vec3(0.0, 1.0, 0.0);
            if (dot(nWorld, toCamera) < 0.0) {
                nWorld = -nWorld;
            }

            waterData = vec4(nWorld * 0.5 + 0.5, 1.0);

            // Opaque water-surface colour for the Fresnel blend in composite.
            col.a = 1.0;
        }
    #endif
    gl_FragData[2] = waterData;
    
	// Get the original texture color before biome tinting for better gray detection
	vec4 originalTexture;
   
    // Store ORIGINAL texture color (before lighting) in colortex4
    vec4 originalTextureColor = originalTexture * vec4(color.rgb, 1.0);
    
    // Apply lighting to get final shadowed color
    vec3 finalColor = col.rgb; // This already has shadows applied
    if(PAPER_WORLD == ON)
    {
        finalColor = vec3(1,1,1);
    }

    #if ENABLE_TEXTURE_OUTLINES == 1
        // Get TEXTURE texture outlines only (no block edges)
        float textureOutline = getTEXTURETextureOutline(coord0, originCol);
        
        // Apply outline as much darker lines for dramatic effect
        float outline = textureOutline * TEXTURE_OUTLINE_STRENGTH;
        finalColor = mix(finalColor, vec3(0.05, 0.05, 0.05), outline);
    #endif

    // Output final lit color to colortex0, original color to colortex4
    gl_FragData[0] = vec4(finalColor, col.a);
	gl_FragData[1] = vec4(originalTextureColor.rgb, 1.0);
}
