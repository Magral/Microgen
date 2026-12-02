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


// Все слои используют premultiplied alpha, как GUI Defold.
// Альфа цитоплазмы пропускает реальное окружение, а не имитирует его тёмной краской.
vec4 gel_over(vec4 base, vec3 color, float alpha)
{
    alpha=clamp(alpha,0.0,1.0);
    return vec4(clamp(color,0.0,1.0)*alpha,alpha)+base*(1.0-alpha);
}

vec4 gel_organelle(vec4 base, vec2 q, vec3 color, vec2 light, float mask, float strength)
{
    float d=length(q);
    float fill=1.0-smoothstep(.86,1.0,d);
    float shell=(1.0-smoothstep(.07,.18,abs(d-.79)))*fill;
    float dome=sqrt(max(0.0,1.0-dot(q,q)));
    float lit=clamp(.52+.28*dome+dot(q,light)*.25,0.0,1.0);
    float spot=1.0-smoothstep(.04,.31,length(q-light*.35));
    base=gel_over(base,color*lit,fill*mask*strength*.62);
    base=gel_over(base,mix(color,vec3(.69,.88,.94),.48),shell*mask*strength*.48);
    return gel_over(base,vec3(.91,.97,.94),spot*fill*mask*strength*.43);
}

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

    // Старая текстура задаёт только индивидуальный силуэт и лёгкую фактуру.
    // Вместо плотного окрашенного тела строим прозрачный гель, мениск и органеллы.
    float mask=rgba.a;
    vec3 inherited=clamp(rgba.rgb/max(mask,.001),0.0,1.0);
    float radius2=dot(source,source);
    float membrane=smoothstep(.19,1.05,radius2);
    float brightness=max(max(inherited.r,inherited.g),inherited.b);
    vec2 normal=source/max(.001,sqrt(radius2));
    vec2 light_dir=tissue_light.xy;
    float facing=dot(normal,light_dir);
    float circulation=dot(source,tissue_flow.xy);
    bool compact=tissue_size.z>.5;
    // Сдвиг вдоль деформированного радиуса находит реальный край атласа,
    // в том числе псевдоподии, а не рисует круг вокруг клетки.
    vec2 outer_point=sample_point*1.105;
    vec2 outer_uv=rotated?vec2(outer_point.y,-outer_point.x):outer_point;
    float outer_inside=1.0-step(1.0,max(abs(outer_point.x),abs(outer_point.y)));
    float outer_alpha=texture(texture_sampler,tissue_atlas.xy+atlas_extent*clamp(outer_uv,-1.0,1.0)).a*outer_inside;
    float rim=clamp(mask-outer_alpha,0.0,1.0);
    float body_rim=smoothstep(.08,.72,rim);
    float dome=sqrt(max(0.0,1.0-min(1.0,radius2)));
    vec3 water=mix(vec3(.20,.51,.56),vec3(.35,.52,.33),tissue_light.w*.45);
    vec3 family=mix(water,tissue_pigment.rgb,.20+.16*tissue_pigment.w);
    float coarse=.5;
    if (!compact) coarse=value_noise(source*7.0+vec2(tissue_wounds.x*.37,2.1));
    float gel_alpha=(compact?.31:.17)+.11*(1.0-dome)+.07*coarse;
    vec3 gel=mix(family,inherited,.12)*( .73+.24*dome+.15*max(facing,0.0));
    rgba=gel_over(vec4(0.0),gel,gel_alpha*mask);
    // Влажный край: узкая голубовато-белая и янтарно-лиловая иризация,
    // не неоновый контур. Спектральный оттенок зависит от локальной стороны.
    float glint=pow(max(0.0,.5+.5*facing),5.0);
    vec3 spectral=mix(vec3(.42,.82,.92),vec3(.83,.63,.48),smoothstep(-.55,.65,-facing));
    if (!compact) spectral=mix(spectral,vec3(.66,.49,.79),smoothstep(.42,.82,coarse)*.42);
    rgba=gel_over(rgba,spectral,body_rim*mask*(.30+.24*glint));
    rgba=gel_over(rgba,vec3(.90,.98,.98),body_rim*mask*glint*.65*tissue_light.z);
    // Ядро, слегка смещённое и с мягким рельефом. У всех форм оно
    // остаётся различимым через полупрозрачную цитоплазму.
    vec2 drift=tissue_flow.xy*.4+vec2(.045,-.035);
    vec2 nq=(source-drift)/vec2(.31,.255);
    float nucleus=1.0-smoothstep(.83,1.0,length(nq));
    vec3 nucleus_color=mix(vec3(.45,.32,.61),family,.14);
    rgba=gel_organelle(rgba,nq,nucleus_color,light_dir,mask,.91);
    if (!compact) {
        float chromatin=value_noise(nq*5.2+vec2(4.0,8.0));
        rgba=gel_over(rgba,vec3(.71,.55,.80),nucleus*mask*smoothstep(.40,.81,chromatin)*.24);
        // Неодинаковые крупные вакуоли с прозрачным содержимым.
        rgba=gel_organelle(rgba,(source-vec2(-.34,.28)-drift*.5)/vec2(.155,.135),
            vec3(.57,.72,.24),light_dir,mask,.71);
        rgba=gel_organelle(rgba,(source-vec2(.36,-.23)+drift*.3)/vec2(.19,.16),
            vec3(.33,.66,.68),light_dir,mask,.43);
        // Непериодическая россыпь золотистых частиц: один ближайший
        // смещённый центр в каждой ячейке, без дополнительных текстур.
        vec2 uv=(source+drift*.28)*14.0+vec2(tissue_wounds.x,1.7);
        vec2 cell=floor(uv);
        float seed=lattice(cell);
        vec2 offset=vec2(lattice(cell+vec2(19.0,3.0)),lattice(cell+vec2(5.0,29.0)));
        float grain_dist=length(fract(uv)-mix(vec2(.22),vec2(.78),offset));
        float granule=(1.0-smoothstep(.07,.12+.14*seed,grain_dist))*step(.36,seed);
        float inner=(1.0-body_rim*.8)*(1.0-nucleus*.93);
        rgba=gel_over(rgba,mix(vec3(.59,.48,.19),vec3(.94,.83,.43),seed),granule*inner*mask*.63);
        float sparkle=1.0-smoothstep(.02,.07,length(fract(uv)-mix(vec2(.22),vec2(.78),offset)-light_dir*.055));
        rgba=gel_over(rgba,vec3(.99,.91,.65),sparkle*granule*inner*mask*.52);
        // Широкий слабый блик придаёт толщину слою без сплошной заливки.
        float sheen=(1.0-smoothstep(.03,.46,length(source-light_dir*.48)))*(1.0-nucleus);
        rgba=gel_over(rgba,vec3(.65,.89,.92),sheen*mask*.14*tissue_light.z);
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
    // Do not overlay periodic procedural fibers: their intersecting bands create
    // a visible square/grid pattern on the membrane. The source portrait already
    // carries the intended soft organic surface detail.
    mediump float wound = clamp(cut * (0.50 + 0.13 * tissue_wounds.z) * membrane, 0.0, 0.48);
    rgba.rgb = mix(rgba.rgb, vec3(0.56, 0.23, 0.34) * rgba.a, wound);
    rgba.rgb = min(rgba.rgb * (1.0 + bite * (0.23 + 0.12 * tissue_contact.w)), vec3(rgba.a));
    out_fragColor = vec4(min(rgba.rgb,vec3(rgba.a)),rgba.a) * var_color * coverage;
}
