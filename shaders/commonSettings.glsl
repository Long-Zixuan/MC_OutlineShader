#define OFF 0
#define ON 1
// Shadow settings
#define ENABLE_SHADOWS OFF // Enable shadow mapping [OFF ON]
#define COLORED_SHADOWS ON // Enable colored shadows [OFF ON]
#define SHADOW_BRIGHTNESS 0.60 //Light levels are multiplied by this number when the surface is in shadows [0.00 0.05 0.10 0.15 0.20 0.25 0.30 0.35 0.40 0.45 0.50 0.55 0.60 0.65 0.70]
#define BLOCK_LIGHT_INTENSITY 1.5 // Controls brightness of block lights (torches, lanterns, etc) [0.0 0.25 0.5 0.75 0.8 0.85 1.0 1.25 1.5 2.0]
#define BLOCK_LIGHT_SHADOW_BOOST 1.25 // Extra block light (torch, lantern, ...) brightness for faces the sun does not reach. 1.0 = no boost（这个值调大，反而影子会亮，故不开放调节） [1.0 1.1 1.25 1.5 1.75 2.0 2.5]

//texture settings - Updated to use style system:
#define Shininess 0.0 //Water sun/moon glint strength and range [0.0 0.25 0.5 0.75 1.0]
#define ENABLE_DIRECTIONAL_LIGHTING 1 // Enable directional lighitng [OFF ON]
#define ENABLE_VORONOI_DISTORTION 0 // Enable voronoi distortion [OFF ON]

// Soft shadow settings
#define SOFT_SHADOWS ON // Enable soft shadows [OFF ON]
#define PCF_SAMPLE 16 //[8 16 32 64]
#define PCF_BLUR_RADIUS 2.0 //[1.0 1.1 1.2 1.3 1.4 1.5 1.6 1.7 1.8 1.9 2.0]

#define shadowMapResolution 1024 //[512 1024 2048 4096 8192]
const int noiseTextureResolution = 256;
#define SHADOW_DISTANCE -1 //[-1 64.0 96.0 128.0 160.0 192.0 224.0 256.0 288.0 320.0 352.0 384.0 416.0 448.0 480.0 512.0]

#define SHADOW_DISTORTION ON // Enable shadow map distortion [0 1]
#define SHADOW_DISTORT_REDUCTION 0.15 // Distortion Reduction [0.05 0.10 0.15 0.20 0.25 0.30]
#define FAR_DISTANCE_BIAS_START 16.0 // Distance where extra bias scaling starts [16.0 24.0 32.0 40.0 48.0 56.0 64.0]
#define FAR_DISTANCE_BIAS_RANGE 48.0 // Range over which bias scales [32.0 48.0 64.0 80.0 96.0 112.0 128.0]
#define FAR_DISTANCE_BIAS_MAX 4.0 // Maximum bias multiplier for far distances [2.0 3.0 4.0 5.0]

#define HALF_LAMBERT 0
#define LAMBERT 1
#define LAMBERT_MODE HALF_LAMBERT //[HALF_LAMBERT LAMBERT]

#define GRAY_BIAS_STRENGTH 0.7 // How much to bias grays toward white [0.0 0.1 0.2 0.3 0.4 0.5 0.6 0.7 0.8 0.9 1.0]
#define GRAY_BIAS_RANGE_MIN 0.15 // Lower bound for gray detection [0.1 0.125 0.15 0.175 0.2 0.225 0.25 0.275 0.3 0.325 0.35 0.375 0.4]
#define GRAY_BIAS_RANGE_MAX 0.9 // Upper bound for gray detection [0.6 0.65 0.7 0.75 0.8 0.85 0.9]
#define GRAY_BIAS_BRIGHTNESS_LIFT 0.6 // How much to brighten biased areas [0.0 0.1 0.2 0.3 0.4 0.5 0.6 0.7 0.8 0.9 1.0]

#define CEL OFF //[OFF ON]

#define ENABLE_TEXTURE_OUTLINES OFF //[OFF ON]
#define TEXTURE_OUTLINE_STRENGTH 0.8 // Outline intensity [0.0 0.5 0.8 1.0 1.5]
#define OUTLINE_THICKNESS 0.5 // Edge thickness [0.5 1.0 1.5 2.0 3.0]
#define PAPER_WORLD OFF // [OFF ON]

// Vanilla's fixed per-face brightness, see
// BlockAndTintGetter.getShade(Direction, boolean shade):
//   down 0.5, up 1.0, north/south 0.8, west/east 0.6
// `oldLighting=true` in shaders.properties bakes exactly this into the vertex colour, but
// only for faces vanilla actually shades: a model can opt out with "shade": false, and that
// is what the cross models of grass, flowers and crops do (they also set
// "ambientocclusion": false), so those keep a factor of 1.0.
// Those cross models are rotated 45 deg, so their normal is diagonal - anything that is not
// clearly axis-aligned is treated as unshaded (1.0) below. That is also what keeps plants
// stable: on a 45 deg normal the x and z components are almost equal, so the axis test would
// flip between 0.6 and 0.8 from pixel to pixel, which shows up as flicker where the two
// quads of a cross model cross each other.
// For the axis-aligned remainder the test reproduces Direction.getNearest(), which walks
// DOWN, UP, NORTH, SOUTH, WEST, EAST and keeps the first maximum - so ties resolve in that
// order (Y before X/Z, and Z before X).
float vanillaFaceShade(vec3 worldNormal) {
    vec3 n = normalize(worldNormal); // zero or NaN normals fall through to 1.0 below
    vec3 a = abs(n);
    float axis = max(a.x, max(a.y, a.z));
    if (!(axis >= 0.85)) return 1.0; // diagonal normal: "shade": false geometry
    if (a.y >= a.x && a.y >= a.z) return (n.y < 0.0) ? 0.5 : 1.0;
    return (a.x > a.z) ? 0.6 : 0.8;
}

// ---------------------------------------------------------------------------
// Sunlight colour (shadowed lighting path only)
// The stylised shadow path lights the lit side with the grayscale toon ramp,
// so direct sunlight reads neutral/cold. Tint only the direct-sun part and
// follow the sun's height: red-orange near the horizon (sunrise/sunset),
// warm yellow high in the sky (noon).
//
// sunAngle is 0 at sunrise, 0.25 at noon, 0.5 at sunset and 0.75 at midnight
// (OptiFine / Iris uniform), so sin(sunAngle * 2pi) is the sun height, positive
// by day and negative at night. "sunHeight" below is that value clamped to
// 0..1, and "dayFade" is exactly 0 at and below the horizon, so the tint is
// exactly white for the whole night and fades in/out smoothly at sunrise and
// sunset. SUN_WARMTH 0 restores the original neutral white.
//
// Callers must stay inside `#if ENABLE_SHADOWS == 1`: the shadows-off path and
// the sky / fog colours are intentionally left untouched.
// ---------------------------------------------------------------------------
#define SUN_WARMTH 1.0 // Strength of the time-of-day sunlight colour [0.0 0.25 0.5 0.75 1.0]
const vec3 SUN_NOON_COLOR = vec3(1.08, 1.00, 0.82);    // warm yellow at noon
const vec3 SUN_HORIZON_COLOR = vec3(1.20, 0.82, 0.55); // red-orange at sunrise / sunset

vec3 getSunlightTint(float sunAngle) {
    float sunHeight = clamp(sin(sunAngle * 6.28318530718), 0.0, 1.0); // 0 horizon, 1 noon
    float dayFade = smoothstep(0.0, 0.08, sunHeight);                 // 0 at / below horizon
    vec3 sunColor = mix(SUN_HORIZON_COLOR, SUN_NOON_COLOR, smoothstep(0.0, 0.8, sunHeight));
    return mix(vec3(1.0), sunColor, dayFade * SUN_WARMTH);
}

vec3 distortShadow(vec3 pos) {
    #if SHADOW_DISTORTION == 1
        float factor = length(pos.xy) + SHADOW_DISTORT_REDUCTION;
        return vec3(pos.xy / factor, pos.z * 0.5);
    #else
        return pos;
    #endif
}

// ---------------------------------------------------------------------------
// Plant wind sway
// The blocks grouped under block.2 in block.properties (grass, flowers, crops,
// saplings, seagrass, sugar cane, ...) are rotated around the bottom centre of
// their block with an axis-angle rotation matrix in gbuffers_textured.vsh (and
// shadow.vsh, so the shadow of a swaying plant moves with it). The bottom
// vertices stay in the ground; the top of the blade rotates by the full wind
// angle. This is the same construction as the Unity grass package's
// AngleAxis3x3() rotation matrix.
// Leaves (block.7) use the same wind field as whole-block translation instead,
// so a cube-shaped leaf block does not get sheared and the canopy stays
// coherent.
// ---------------------------------------------------------------------------
#define PLANT_SWAY OFF // [OFF ON]
#define PLANT_SWAY_AMPLITUDE 0.15 // Maximum sway angle for grass/flowers (radians), block offset for leaves [0.0 0.05 0.10 0.15 0.20 0.25 0.30 0.40 0.50]
#define PLANT_SWAY_FREQUENCY 1.0 // Sway speed multiplier [0.25 0.5 0.75 1.0 1.25 1.5 2.0 2.5 3.0]
#define PLANT_PLAYER_INTERACTION ON // [OFF ON]

// Player-grass interaction tuning. Only the local player is available to
// shaders, so this is not a multiplayer player list.
const float PLANT_PLAYER_RADIUS = 1.6;
const float PLANT_PLAYER_ANGLE = 1.2;  // max push angle in radians
const float PLAYER_EYE_HEIGHT = 1.62;  // approx. feet offset from eye position

// ---------------------------------------------------------------------------
// Plant translucency
// The swaying plants in block.2 (id 2: grass, flowers, crops, saplings, ...)
// should not fall to a dark, desaturated silhouette when the sun is behind
// them. With this option ON, the shadowed lighting path pushes their chroma
// outward and lifts the brightness a little, scaled by shadowAmount
// (0 = sunlit, 1 = fully backlit / shadowed). Leaves (block.7, id 7) are
// intentionally excluded. OFF (the default) keeps the original picture.
// ---------------------------------------------------------------------------
#define PLANT_TRANSLUCENCY OFF // Plant translucency: backlit swaying plants become brighter and more saturated (leaves excluded) [OFF ON]
#define PLANT_BACKLIGHT_SATURATION 1.0 // Extra saturation for backlit plants (only with PLANT_TRANSLUCENCY ON) [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define PLANT_BACKLIGHT_BRIGHTNESS 1.25 // Brightness lift for backlit plants (only with PLANT_TRANSLUCENCY ON) [1.0 1.1 1.25 1.5 1.75 2.0]

// ---------------------------------------------------------------------------
// Water
// WATER_REFLECTIONS = OFF leaves the water exactly as it looked before. When it
// is ON, gbuffers_water.fsh writes the water face normal (top, side and bottom)
// to colortex2; composite.fsh applies a procedural screen-space wave distortion
// and samples the opaque lake-bed snapshot (colortex3). A Fresnel term keeps the
// water transparent everywhere, only slightly less transparent at grazing
// angles. No screen-space or sky reflection is used.
// ---------------------------------------------------------------------------
#define WATER_REFLECTIONS OFF // [OFF ON]
#define WATER_UV_DISTORTION 0.02 // UV distortion of the underwater view [0.00 0.01 0.02 0.03 0.04 0.05]

// Depth-based sunlight absorption for the water bottom (MC 1.17+ only).
#define WATER_DEPTH_ABSORPTION ON // [OFF ON]
// Absorption rate multiplier (MC 1.17+ only). 1.0 keeps the previous value.
#define WATER_ABSORPTION_RATE 0.5 // [0.0 0.25 0.5 0.75 1.0 1.5 2.0 3.0 4.0]

// Wind tilt vector: direction and strength of the wind at this world position.
// For grass/flowers the length is used as a rotation angle (radians); for
// leaves it is used as a horizontal block offset. weatherBoost is 1.0 in clear
// weather and grows with rainStrength / thunderStrength.
vec2 getPlantSwayTilt(vec3 relPos, vec3 cameraPos, float time, float weatherBoost) {
    vec2 worldXZ = relPos.xz + cameraPos.xz;

    // weatherBoost must NOT be multiplied into time: time is large, so a
    // changing boost during a weather transition would jump the phase and make
    // the plants twitch. Keep time at the fixed frequency instead.
    float t = time * PLANT_SWAY_FREQUENCY;

    // Approximate the old "frequency = weatherBoost" behaviour with three
    // fixed-frequency layers (1x, 2x, 3x). Their phases never jump; only the
    // weights change with the weather, so transitions stay smooth.
    float b = clamp(weatherBoost, 1.0, 3.0);
    float w1 = max(0.0, 1.0 - abs(b - 1.0));
    float w2 = max(0.0, 1.0 - abs(b - 2.0));
    float w3 = max(0.0, 1.0 - abs(b - 3.0));

    float spatial = dot(worldXZ, vec2(0.45, 0.32));
    float p1 = spatial + t * 1.9;
    float p2 = spatial + t * 1.9 * 2.0;
    float p3 = spatial + t * 1.9 * 3.0;

    float sway =
          w1 * (sin(p1) * 0.7 + sin(p1 * 0.53 + 1.7) * 0.3)
        + w2 * (sin(p2) * 0.7 + sin(p2 * 0.53 + 1.7) * 0.3)
        + w3 * (sin(p3) * 0.7 + sin(p3 * 0.53 + 1.7) * 0.3);

    float side = 0.35 * (
          w1 * sin(p1 * 1.31 + 0.6)
        + w2 * sin(p2 * 1.31 + 0.6)
        + w3 * sin(p3 * 1.31 + 0.6)
    );

    float gustSpatial = dot(worldXZ, vec2(0.07, -0.05));
    float g1 = gustSpatial + t * 0.45;
    float g2 = gustSpatial + t * 0.45 * 2.0;
    float g3 = gustSpatial + t * 0.45 * 3.0;
    float gust = 0.65 + 0.35 * (
          w1 * sin(g1)
        + w2 * sin(g2)
        + w3 * sin(g3)
    );

    vec2 tilt = (vec2(0.8, 0.6) * sway + vec2(-0.6, 0.8) * side) * gust;
    return tilt * (PLANT_SWAY_AMPLITUDE * weatherBoost);
}

// Whole-block horizontal displacement, used by the cube-shaped leaves.
vec3 getPlantSwayOffset(vec3 relPos, vec3 cameraPos, float heightFactor,
                        float time, float weatherBoost) {
    float weight = clamp(heightFactor, 0.0, 1.0);
    weight *= weight;
    vec2 tilt = getPlantSwayTilt(relPos, cameraPos, time, weatherBoost);
    return vec3(tilt.x, 0.0, tilt.y) * weight;
}

// Rotation matrix around an arbitrary axis (Rodrigues). Same construction as
// AngleAxis3x3() in the Unity grass package (Shaders/lib/Grass.hlsl, itself
// sourced from keijiro's gist). GLSL's mat3 constructor takes columns, hence
// the ordering below.
mat3 angleAxis3x3(float angle, vec3 axis) {
    float s = sin(angle);
    float c = cos(angle);
    float t = 1.0 - c;
    float x = axis.x;
    float y = axis.y;
    float z = axis.z;

    return mat3(
        t * x * x + c,     t * x * y + s * z, t * x * z - s * y,
        t * x * y - s * z, t * y * y + c,     t * y * z + s * x,
        t * x * z + s * y, t * y * z - s * x, t * z * z + c
    );
}

// Rotate a plant vertex around the bottom centre of its block. heightFactor is
// 0 at the base (never moves) and 1 at the top. Wind and the local player push
// are composed into one rotation.
vec3 rotatePlantAroundBase(vec3 pos, float heightFactor, vec3 blockCenter,
                           vec3 cameraPos, float time, float weatherBoost,
                           vec3 playerPosRel) {
    float h = clamp(heightFactor, 0.0, 1.0);
    if (h <= 0.0) {
        return pos;
    }

    vec3 pivot = vec3(blockCenter.x, pos.y - h, blockCenter.z);
    mat3 rotation = mat3(1.0);

    // Wind bend.
    vec2 tilt = getPlantSwayTilt(blockCenter, cameraPos, time, weatherBoost);
    float windAngle = length(tilt);

    if (windAngle > 1e-5) {
        vec3 windDir = vec3(tilt.x, 0.0, tilt.y) / windAngle;
        vec3 windAxis = normalize(cross(vec3(0.0, 1.0, 0.0), windDir));
        rotation = angleAxis3x3(windAngle * h, windAxis);
    }

#if PLANT_PLAYER_INTERACTION == 1
    // The player pushes the grass away from their feet. playerPosRel is the
    // player's feet position relative to the camera, in the same space as
    // blockCenter.
    vec2 toGrass = blockCenter.xz - playerPosRel.xz;
    float distanceToPlayer = length(toGrass);
    distanceToPlayer = max(distanceToPlayer, 0.0001);
    float verticalOffset = (blockCenter.y - 0.5) - playerPosRel.y;

    if (abs(verticalOffset) < 2.0) {
        float influence = max(0.0, 1.0 - distanceToPlayer / PLANT_PLAYER_RADIUS);
        influence *= influence;

        if (influence > 1e-4) {
            vec3 pushDir = vec3(toGrass.x, 0.0, toGrass.y) / distanceToPlayer;
            vec3 pushAxis = normalize(cross(vec3(0.0, 1.0, 0.0), pushDir));
            mat3 pushRotation = angleAxis3x3(
                PLANT_PLAYER_ANGLE * influence * h, pushAxis
            );
            rotation = pushRotation * rotation;
        }
    }
#endif

    return pivot + rotation * (pos - pivot);
}