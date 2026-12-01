#version 140

in highp vec2 var_texcoord0;
in mediump vec4 var_color;

out vec4 out_fragColor;

uniform lowp sampler2D texture_sampler;
uniform fs_uniforms
{
    highp vec4 tissue_atlas;     // Atlas center and signed half-extents.
    mediump vec4 tissue_size;    // Portrait half-extents in body radii.
    mediump vec4 tissue_strain;  // Local spring strain and lag.
    mediump vec4 tissue_waves;   // Phase and amplitude of the three- and five-lobed waves.
    mediump vec4 tissue_flow;    // Cytoplasm drift, breathing, and membrane curl.
    mediump vec4 tissue_contact; // Feeding direction, strength, and chewing wave.
    mediump vec4 tissue_wounds;  // Wound phase, severity, and circulation.
    mediump vec4 tissue_pigment; // Absorbed color and its concentration.
    highp vec4 tissue_fragment;  // Enabled, start, end, and shared tear phase.
};

#include "/main/tissue_deform.glsl"

void main()
{
    highp vec2 atlas_extent = abs(tissue_atlas.zw);
    highp vec2 atlas_local = (var_texcoord0 - tissue_atlas.xy) / atlas_extent;
    bool rotated = tissue_atlas.z < 0.0;
    // Atlas packing rotates clockwise in image space, where Y points down.
    mediump vec2 p = (rotated ? vec2(-atlas_local.y, atlas_local.x) : atlas_local) * 1.24 * tissue_size.xy;
    mediump float bite=0.0, cut=0.0;
    mediump vec2 source;
    if (tissue_size.z > 0.5) {
        // Small animals retain the same inherited spring and breathing as the
        // detailed version. Their small footprint needs no vessel or wound warp.
        vec2 q=p/tissue_flow.z-tissue_strain.zw;
        vec2 strain=tissue_strain.xy;
        source=vec2((1.0-strain.x)*q.x-strain.y*q.y,(1.0+strain.x)*q.y-strain.y*q.x)
            /(1.0-dot(strain,strain));
        float r=max(length(source),0.001);
        vec2 n=source/r;
        vec2 h2=tissue_complex(n,n);
        vec2 h3=tissue_complex(h2,n);
        source/=1.0+min(r,1.2)*(dot(h3,tissue_waves.xy)+dot(n,tissue_flow.xy));
    } else source=tissue_sample(p,bite,cut);
    mediump vec2 sample_point = source / tissue_size.xy;

    mediump float edge = max(abs(sample_point.x), abs(sample_point.y));
    mediump float coverage = 1.0 - smoothstep(0.992, 1.0, edge);
    sample_point = clamp(sample_point, vec2(-1.0), vec2(1.0));
    highp vec2 warped = rotated ? vec2(sample_point.y, -sample_point.x) : sample_point;
    mediump vec4 rgba = texture(texture_sampler, tissue_atlas.xy + atlas_extent * warped);

    if (tissue_fragment.x > 0.5) {
        // All pieces remap the angle with the same curve, so neighboring masks
        // share the same torn edge and cover the original tissue exactly.
        highp float r = length(source);
        highp float theta = r > 0.0 ? atan(-source.y, source.x) : 0.0;
        highp float phase = tissue_fragment.w;
        highp float tear = 0.17 * sin(r * 12.0 + phase) + 0.06 * sin(r * 29.0 - phase);
        const highp float turn = 6.283185307179586;
        highp float cut_angle = mod(theta + tear, turn);
        highp float first = tissue_fragment.y;
        highp float last = tissue_fragment.z;
        bool inside = last <= turn ? cut_angle >= first && cut_angle < last
            : cut_angle >= first || cut_angle < last - turn;
        if (!inside) discard;
    }

    // Circulation carries accumulated pigment through the folds of the moving membrane.
    mediump float radius2 = dot(source, source);
    mediump float membrane = smoothstep(0.19, 1.05, radius2);
    mediump float brightness = max(max(rgba.r, rgba.g), rgba.b);
    mediump float circulation = dot(source, tissue_flow.xy);
    mediump float stain = tissue_pigment.w * (0.24 + 0.24 * membrane + 0.55 * circulation);
    rgba.rgb = mix(rgba.rgb, tissue_pigment.rgb * brightness, stain);
    // Нерегулярная микрофактура и влажный краевой блик усиливают ощущение
    // живой мембраны. Несоизмеримые частоты не образуют периодическую сетку.
    mediump float surface_radius=sqrt(radius2);
    mediump vec2 surface_normal=source/max(0.001,surface_radius);
    mediump vec2 key_light=normalize(vec2(-0.52,0.84));
    mediump float edge_sheen=smoothstep(0.48,0.92,surface_radius)
        *(1.0-smoothstep(0.94,1.08,surface_radius));
    mediump float light_facing=max(0.0,dot(surface_normal,key_light));
    // Широкое направленное освещение формирует объём всей мембраны,
    // а не только тонкий краевой блик. Нижняя полусфера получает мягкую
    // контактную тень, чтобы организм не выглядел плоской наклейкой.
    mediump float diffuse=smoothstep(-0.78,0.78,dot(surface_normal,key_light));
    mediump float underside=1.0-smoothstep(-0.88,-0.12,surface_normal.y);
    mediump float volume_light=0.78+0.22*diffuse-0.075*underside;
    rgba.rgb*=volume_light;
    mediump float subsurface=1.0-smoothstep(0.12,0.88,length(source+vec2(0.16,-0.22)));
    rgba.rgb=mix(rgba.rgb,min(vec3(rgba.a),rgba.rgb*1.08+vec3(0.018,0.035,0.026)),subsurface*0.20);
    mediump float wet_highlight=pow(light_facing,3.2)*edge_sheen*(0.24+0.10*tissue_flow.w);
    mediump float ripple=sin(source.x*8.3+sin(source.y*6.7+tissue_flow.w*0.2))
        *sin(source.y*10.9-source.x*4.1);
    mediump float grain=sin(source.x*19.7+source.y*13.1+ripple)
        *cos(source.y*17.3-source.x*7.1);
    mediump float mottling=grain*membrane*(1.0-smoothstep(0.86,1.08,surface_radius));
    rgba.rgb=min(rgba.rgb*(1.0+mottling*0.025),vec3(rgba.a));
    rgba.rgb=mix(rgba.rgb,min(vec3(rgba.a),rgba.rgb*1.18+vec3(0.025,0.055,0.045)),wet_highlight*0.44);
    mediump float wound = clamp(cut * (0.50 + 0.13 * tissue_wounds.z) * membrane, 0.0, 0.48);
    rgba.rgb = mix(rgba.rgb, vec3(0.56, 0.23, 0.34) * brightness, wound);
    rgba.rgb = min(rgba.rgb * (1.0 + bite * (0.23 + 0.12 * tissue_contact.w)), vec3(rgba.a));
    out_fragColor = rgba * var_color * coverage;
}
