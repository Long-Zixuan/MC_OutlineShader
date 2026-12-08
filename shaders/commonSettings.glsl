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

const int shadowMapResolution = 1024; //[512 1024 2048 4096 8192]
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
const float PLANT_PLAYER_RADIUS = 1.0; // GrassCollider.radius default in the Unity project
const float PLAYER_EYE_HEIGHT = 1.62;  // approx. feet offset from eye position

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

// Wind tilt vector: direction and strength of the wind at this world position.
// For grass/flowers the length is used as a rotation angle (radians); for
// leaves it is used as a horizontal block offset. weatherBoost is 1.0 in clear
// weather and grows with rainStrength / thunderStrength.
vec2 getPlantSwayTilt(vec3 relPos, vec3 cameraPos, float time, float weatherBoost) {
    vec2 worldXZ = relPos.xz + cameraPos.xz;
    float t = time * PLANT_SWAY_FREQUENCY;

    // Two overlapping waves make the motion less mechanical and a slow gust
    // makes some patches move more than others. Everything is a function of
    // world XZ, so neighbouring plants sway together instead of individually.
    float phase = dot(worldXZ, vec2(0.45, 0.32)) + t * 1.9;
    float sway = sin(phase) * 0.7 + sin(phase * 0.53 + 1.7) * 0.3;
    float side = sin(phase * 1.31 + 0.6) * 0.35;
    float gust = 0.65 + 0.35 * sin(dot(worldXZ, vec2(0.07, -0.05)) + t * 0.45);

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

// Same as GetPerpendicularVector() in the Unity grass package
// (Shaders/lib/Grass.hlsl). v is in the blade-local frame:
// x = world x, y = world z, z = world y.
vec3 getPerpendicularVector(vec3 v) {
    vec3 perp = vec3(-v.y, v.x, 0.0);
    if (length(perp) < 0.001) {
        perp = vec3(0.0, -v.z, v.y);
    }
    return normalize(perp);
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
    // Ported from grassGeo() in the Unity grass package:
    //   playerDir      = normalize(PlayerPos - worldPos)
    //   playerDistance = distance(PlayerPos, worldPos)
    //   playerAxis     = GetPerpendicularVector(float3(playerDir.x, playerDir.z, playerDir.y))
    //   playerSample   = max(PlayerRadius - playerDistance, 0)
    //   angle          = PI * playerSample
    // PlayerRadius is GrassCollider.radius (default 1.0), and the distance is
    // 3D, exactly like Unity's distance(); there is no extra vertical cutoff.
    vec3 rootPos = vec3(blockCenter.x, blockCenter.y - 0.5, blockCenter.z);
    vec3 toPlayer = playerPosRel - rootPos;
    float playerDistance = length(toPlayer);

    // Unity's normalize() is undefined at exactly zero. Keep a stable fallback
    // only for that degenerate case; this is not a distance cutoff.
    vec3 playerDir = (playerDistance > 1e-5)
        ? toPlayer / playerDistance
        : vec3(0.0, 1.0, 0.0);

    // Unity passes (x, z, y) because its blade-local frame has z up. The
    // returned axis is local, so map it back to world: (x, y, z) -> (x, z, y).
    vec3 localDir = vec3(playerDir.x, playerDir.z, playerDir.y);
    vec3 localAxis = getPerpendicularVector(localDir);
    vec3 playerAxis = vec3(localAxis.x, localAxis.z, localAxis.y);

    float playerSample = max(PLANT_PLAYER_RADIUS - playerDistance, 0.0);
    float playerAngle = 3.14159265359 * playerSample;

    if (playerAngle > 1e-5) {
        // Unity composes wind * player, i.e. the player rotation is applied
        // first and the wind tilt is applied on top of it.
        rotation = rotation * angleAxis3x3(playerAngle * h, playerAxis);
    }
#endif

    return pivot + rotation * (pos - pivot);
}