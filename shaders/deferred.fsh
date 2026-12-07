#version 120

// Opaque-scene snapshot, taken after the opaque gbuffers and before the
// translucent pass. The water is therefore not part of this image, which makes
// it the correct source for the water refraction in composite.fsh: the lake bed
// and everything above it are available without the water surface.
uniform sampler2D colortex0;

varying vec2 texcoord;

/* RENDERTARGETS:3 */
void main() {
    gl_FragData[0] = texture2D(colortex0, texcoord);
}
