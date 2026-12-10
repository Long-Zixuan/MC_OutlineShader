#version 120
#include "commonSettings.glsl"
uniform sampler2D texture;

varying vec2 texcoord;
varying vec4 glcolor;

void main() {
    // Bias the glint lookup to a slightly coarser mip. The glint texture is a
    // fine, scrolling line pattern; at normal item distances the default LOD
    // changes every frame and produces shimmering / moire. A small positive
    // bias trades a little sharpness for a stable pattern.
    vec4 color = texture2D(texture, texcoord, 1.0) * glcolor;

    // The glint texture is normally rendered unlit: its own texture and
    // gl_Color already carry the enchantment strength. Multiplying by the
    // lightmap here made the scrolling glint pulse and produced the moire /
    // flickering pattern. gl_Color.a is the "Glint Strength" value.
    color.rgb *= glcolor.a;

/* DRAWBUFFERS:0 */
    gl_FragData[0] = color; //gcolor
    if(PAPER_WORLD == ON)
    {
        gl_FragData[0] = vec4(1,1,1,1);
    }
}
