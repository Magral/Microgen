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
    mediump vec4 tissue_light;
    mediump vec4 tissue_wounds;  // Wound phase, severity, and circulation.
    mediump vec4 tissue_pigment; // Absorbed color and its concentration.
    highp vec4 tissue_fragment;  // Enabled, start, end, and shared tear phase.
};

#include "/main/tissue_deform.glsl"
#include "/visual_core/materials/noise.glsl"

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

    // Полностью прозрачные пиксели не требуют освещения, шума или маски разрыва.
    if (rgba.a <= 0.0 || coverage <= 0.0) { out_fragColor=vec4(0.0); return; }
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
    // A restrained subsurface rim catches light on the living membrane without
    // drawing repeated fibers or a synthetic grid over the original tissue art.
    if (tissue_size.z < 0.5) {
        mediump float rim = smoothstep(0.62, 0.88, radius2)
            * (1.0 - smoothstep(0.94, 1.10, radius2));
        mediump float rim_flow = 0.78 + 0.22 * clamp(circulation * 2.0 + 0.5, 0.0, 1.0);
        mediump vec3 rim_color = mix(vec3(0.10, 0.18, 0.22), tissue_pigment.rgb, 0.32);
        // Directional volume on large bodies, preserving the original contour and alpha.
        mediump float dome = sqrt(max(0.0, 1.0 - min(1.0, radius2)));
        mediump vec2 light_dir = tissue_light.xy;
        mediump float lit = clamp(0.58 + 0.40 * dome + dot(source, light_dir)*0.27, 0.48, 1.18);
        // Локальное рассеянное освещение: широкое пятно и более глубокая
        // противоположная сторона; без повторяющейся сетки и новых текстур.
        mediump vec2 highlight_pos = light_dir*0.44+tissue_flow.xy*0.35;
        mediump float soft_light = 1.0-smoothstep(0.04,0.72,length(source-highlight_pos));
        mediump float deep_side = smoothstep(0.0,0.85,dot(source,-light_dir));
        mediump float inner_light = soft_light*(1.0-smoothstep(0.74,1.10,radius2));
        // Влажный блик следует деформированной поверхности, не меняя альфа-контур.
        mediump float facing = max(0.0, dot(source / max(0.001,sqrt(radius2)), light_dir));
        mediump float wet_rim = facing*facing*facing*rim;
        // Плавное перетекание света вслед за внутренним движением ткани.
        mediump float shimmer = 0.86 + 0.14 * clamp(0.5 + circulation * 4.0,0.0,1.0);
        // Непериодическая микрофактура общей библиотеки: только подробный LOD.
        // Два масштаба рельефа привязаны к деформированной ткани, не к экрану.
        mediump vec2 grain_uv = source*9.0 + vec2(3.1,7.3);
        mediump float coarse = value_noise(grain_uv*0.52);
        // Второй масштаб только у главного организма и крупных боссов.
        mediump float grain = coarse;
        if (tissue_size.w < 0.5 || tissue_size.w > 2.5)
            grain = value_noise(grain_uv+vec2(coarse*0.7,-coarse*0.5));
        mediump float interior = 1.0-smoothstep(0.52,0.95,radius2);
        mediump float depth_shade = 0.84 + 0.29*lit - 0.17*deep_side;
        // Мягкие складки и неодинаковая плотность цитоплазмы. Используем уже
        // вычисленный шум: дополнительные выборки и периодическая сетка не нужны.
        mediump float folds = smoothstep(0.35,0.70,coarse);
        mediump float density = smoothstep(0.28,0.78,grain);
        depth_shade += (coarse-0.5)*0.22*interior+(grain-0.5)*0.14;
        depth_shade -= folds*deep_side*interior*0.09;
        mediump float scatter = (1.0-density)*inner_light*interior;
        mediump vec3 water_tint=mix(vec3(0.11,0.20,0.25),vec3(0.20,0.22,0.09),tissue_light.w);
        mediump vec3 glow_tint = mix(water_tint,tissue_pigment.rgb*0.20,0.36);
        rgba.rgb = min(max(vec3(0.0),rgba.rgb * depth_shade
            + rim_color * brightness * rim * rim_flow * 0.38
            + glow_tint*brightness*(inner_light*1.35+scatter*0.42)*rgba.a*tissue_light.z
            + vec3(0.12,0.16,0.14)*wet_rim*brightness*rgba.a*shimmer*tissue_light.z), vec3(rgba.a));
    }
    // Фенотипы врагов: структуры остаются внутри исходной альфа-мембраны.
    // Мелкие NPC используют прежний компактный LOD; столкновения неизменны.
    if (tissue_size.z < 0.5 && tissue_size.w > 0.5) {
        float role=tissue_size.w;
        vec2 q=source+tissue_flow.xy*0.35;
        float inner=1.0-smoothstep(0.50,0.82,radius2);
        float chamber=0.0;
        float lumen=0.0;
        float chamber_edge=0.0;
        float duct=0.0;
        vec3 organ_tint=vec3(.76,.49,.30);
        if (role < 1.5) {
            // Парные продолговатые пищеварительные камеры охотника.
            vec2 v=vec2(q.x+0.12,abs(q.y)-0.25)/vec2(.34,.18);
            float d=length(v);
            chamber=1.0-smoothstep(.70,1.08,d);
            chamber_edge=1.0-smoothstep(.08,.20,abs(d-.82));
            lumen=1.0-smoothstep(.10,.62,length(v+vec2(.12,-.16)));
        } else if (role < 2.5) {
            // Секреторный резервуар и канал в передней части плюющей амёбы.
            vec2 v=(q-vec2(.32,0.0))/vec2(.25,.30);
            float d=length(v);
            chamber=1.0-smoothstep(.66,1.05,d);
            chamber_edge=1.0-smoothstep(.08,.20,abs(d-.82));
            lumen=1.0-smoothstep(.12,.65,length(v+vec2(.14,.08)));
            duct=(1.0-smoothstep(.035,.075,abs(q.y-.05*sin(q.x*9.0))))
                *smoothstep(.40,.50,q.x)*(1.0-smoothstep(.73,.84,q.x));
            organ_tint=vec3(.72,.86,.35);
        } else {
            // Крупные враги: несколько неодинаковых долей вокруг центральной ткани.
            float theta=atan(q.y,q.x+0.00001);
            float n=role>3.5?5.0:3.0;
            float sector=floor(theta*n/6.2831853+0.5)*6.2831853/n;
            float offset=.41+.065*sin(sector*2.7+tissue_wounds.x);
            vec2 axis=vec2(cos(sector),sin(sector));
            vec2 tangent=vec2(-axis.y,axis.x);
            vec2 delta=q-axis*offset;
            vec2 v=vec2(dot(delta,axis),dot(delta,tangent))/vec2(.27,.18);
            float d=length(v);
            chamber=1.0-smoothstep(.66,1.07,d);
            chamber_edge=1.0-smoothstep(.06,.19,abs(d-.85));
            lumen=1.0-smoothstep(.10,.62,length(v-vec2(dot(tissue_light.xy,axis),dot(tissue_light.xy,tangent))*.22));
            // Питающие каналы от центрального ядра к неодинаковым долям.
            float along=dot(q,axis);
            duct=(1.0-smoothstep(.025,.065,abs(dot(q,tangent)-.035*sin(along*11.0+sector))))
                *smoothstep(.14,.24,along)*(1.0-smoothstep(.54,.65,along));
            organ_tint=role>3.5?vec3(.66,.84,.71):vec3(.64,.49,.80);
        }
        float opacity=inner*rgba.a;
        float pulse=.84+.16*clamp(tissue_flow.w,0.0,1.0);
        // Плотные перегородки и подсвеченная жидкость различимы даже в общем плане.
        // RGB ограничен исходной альфой, контур и фрагменты ткани не меняются.
        rgba.rgb=mix(rgba.rgb,rgba.rgb*.40,chamber*inner*.62);
        rgba.rgb=min(rgba.rgb+organ_tint*opacity*(lumen*.26*pulse+chamber_edge*.12+duct*.075),vec3(rgba.a));
    }
    // Компактный LOD получает только дешёвую цветовую светотень: мелкая
    // добыча и противники не сливаются с водой, без шума и новых выборок.
    if (tissue_size.z > 0.5) {
        mediump float side=clamp(dot(source,tissue_light.xy)*0.18,-0.16,0.16);
        mediump vec3 water=mix(vec3(.12,.22,.28),vec3(.24,.25,.10),tissue_light.w);
        rgba.rgb=min(max(vec3(0.0),rgba.rgb*(1.0+side)+water*brightness*rgba.a*max(0.0,side)),vec3(rgba.a));
    }
    // Do not overlay periodic procedural fibers: their intersecting bands create
    // a visible square/grid pattern on the membrane. The source portrait already
    // carries the intended soft organic surface detail.
    mediump float wound = clamp(cut * (0.50 + 0.13 * tissue_wounds.z) * membrane, 0.0, 0.48);
    rgba.rgb = mix(rgba.rgb, vec3(0.56, 0.23, 0.34) * brightness, wound);
    rgba.rgb = min(rgba.rgb * (1.0 + bite * (0.23 + 0.12 * tissue_contact.w)), vec3(rgba.a));
    out_fragColor = rgba * var_color * coverage;
}
