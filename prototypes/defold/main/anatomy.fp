#version 140

in highp vec2 var_texcoord0;
in mediump vec4 var_color;
out vec4 out_fragColor;

uniform fs_uniforms
{
    mediump vec4 anatomy_ranks;
    mediump vec4 anatomy_glands;
    mediump vec4 anatomy_action;
    mediump vec4 anatomy_hunt;
    mediump vec4 anatomy_barrier;
    mediump vec4 anatomy_mouth;
    mediump vec4 anatomy_body;
    mediump vec4 anatomy_edge;
    mediump vec4 anatomy_lip;
    mediump vec4 anatomy_growth;
    mediump vec4 anatomy_process;
    mediump vec4 anatomy_ultimate;
    mediump vec4 anatomy_appendages;
    mediump vec4 tissue_strain;
    mediump vec4 tissue_waves;
    mediump vec4 tissue_flow;
    mediump vec4 tissue_contact;
    mediump vec4 tissue_light;
    mediump vec4 tissue_wounds;
    mediump vec4 anatomy_shape_12;
    mediump vec4 anatomy_shape_34;
    mediump vec4 anatomy_shape_56;
    mediump vec4 anatomy_shape_78;
    mediump vec4 anatomy_shape_rest;
};

#include "/main/tissue_deform.glsl"
#include "/main/gel_contour.glsl"

const float TAU = 6.283185307;

vec4 layer(vec4 base, vec3 pigment, float alpha)
{
    return vec4(pigment * alpha, alpha) + base * (1.0 - alpha);
}

float line_mask(float signed_distance, float width, float feather)
{
    return 1.0 - smoothstep(width - feather, width + feather, abs(signed_distance));
}

// Draw the nearest anchor in the radial array. Every repeat ends before its neighbor.
vec2 radial_cell(float angle, float count)
{
    float phase = angle / TAU * count;
    float index = floor(phase + 0.5);
    return vec2((phase - index) * TAU / count, index);
}

vec2 rotate_complex(vec2 a, vec2 b)
{
    return vec2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
}

float silhouette(vec2 normal)
{
    return gel_contour(normal,anatomy_shape_12,anatomy_shape_34,anatomy_shape_56,anatomy_shape_78,anatomy_shape_rest.x).x;
}

vec4 gland(vec4 base, vec2 p, float angle, float count, float offset,
           float radius, float size, vec3 pigment, float time, float kind)
{
    vec2 sector = radial_cell(angle - offset, count);
    float anchor = sector.y * TAU / count + offset;
    vec2 normal = vec2(cos(anchor), sin(anchor));
    vec2 origin = radius * silhouette(normal) * normal;
    // Секреторные органы не сокращаются синхронно: разные скорости и фазы.
    float rate=kind<.5?2.3:kind<1.5?3.15:1.75;
    float activation=kind<.5?anatomy_action.w:kind<1.5?anatomy_process.x:min(1.0,anatomy_barrier.w/3.0);
    float pulse=1.0+(0.075+0.055*activation)*sin(time*rate+anchor*1.9+kind*1.3);
    // Локальные оси железы привязаны к мембране, а не к экрану.
    vec2 delta = (p - origin) / (size * pulse);
    vec2 body = vec2(dot(delta,normal),dot(delta,vec2(-normal.y,normal.x)));
    // Кислотный мешок, вытянутая ферментная камера, парная инфекционная железа.
    vec2 proportion = kind < 0.5 ? vec2(0.82,1.10)
        : kind < 1.5 ? vec2(1.30,0.64) : vec2(0.86,1.13);
    body /= proportion;
    float r = length(body);
    // Даже у парной железы organic <= 1.27, её ореол заканчивается
    // при edge=1.35. Вне r=1.80 все вклады строго нулевые.
    if (r > 1.80) return base;
    float theta = atan(body.y, body.x+0.00001);
    float organic = 1.0 + 0.065 * sin(theta * 3.0 + anchor * 1.7)
        + 0.035 * sin(theta * 5.0 - anchor * 1.1);
    if (kind > 1.5) organic += 0.17*cos(theta*2.0+3.14159265);
    float edge = r / organic;
    float volume = 1.0 - smoothstep(0.58, 1.02, edge);
    float rim = line_mask(edge - 0.84, 0.050, 0.080);
    float shadow = 1.0 - smoothstep(0.10, 0.82, length(body + vec2(-0.18, 0.24)));
    float nucleus;
    if (kind < 0.5) {
        // Один большой резервуар кислоты с тёмным ободом.
        nucleus = 1.0-smoothstep(0.15,0.65,length(body+vec2(0.08,-0.10)));
    } else if (kind < 1.5) {
        // Секреторный канал с двумя камерами на его концах.
        nucleus = 1.0-smoothstep(0.08,0.39,length(vec2(abs(body.x)-0.37,body.y)));
    } else {
        // Два ядра в общей оболочке инфекции.
        nucleus = 1.0-smoothstep(0.10,0.42,length(vec2(body.x,abs(body.y)-0.38)));
    }
    // Сферический рельеф: свет по локальной нормали, не по экранным полосам.
    vec2 surface = body / max(1.0, edge);
    float dome = sqrt(max(0.0, 1.0 - min(1.0, dot(surface, surface))));
    vec3 surface_normal = normalize(vec3(surface, max(0.05, dome)));
    vec2 gland_light=vec2(dot(tissue_light.xy,normal),dot(tissue_light.xy,vec2(-normal.y,normal.x)));
    vec3 light = normalize(vec3(gland_light*0.78, 0.82));
    float diffuse = 0.35 + 0.65 * max(0.0, dot(surface_normal, light));
    float specular = pow(max(0.0, dot(surface_normal, normalize(light + vec3(0.0,0.0,1.0)))), 12.0);
    float glint = 1.0 - smoothstep(0.025, 0.20, length(body-gland_light*.34));
    float vessel = line_mask(body.y - 0.11 * sin(body.x * 2.7 + anchor), 0.036, 0.022)
        * smoothstep(0.16, 0.38, edge) * (1.0 - smoothstep(0.70, 0.91, edge));
    float capillary = line_mask(body.x - 0.10 * sin(body.y * 2.6 - anchor * 1.3),0.024,0.016)
        * smoothstep(0.22,0.40,edge) * (1.0-smoothstep(0.62,0.84,edge));
    float branch = line_mask(body.x+body.y*0.52-0.085*sin(body.y*3.1+anchor),0.014,0.012)
        * smoothstep(0.32,0.49,edge) * (1.0-smoothstep(0.67,0.83,edge));
    float perfusion = 0.64+0.36*sin(time*2.6-body.x*4.2+anchor);
    float halo = 1.0 - smoothstep(1.0, 1.35, edge);
    base = layer(base, pigment * 0.28, halo * 0.12);
    // Тёмная толща и мягкая полупрозрачная кромка секреторного мешка.
    float transmission=(1.0-smoothstep(.55,1.02,edge))*smoothstep(.12,.85,edge);
    base = layer(base, pigment * (0.27 + diffuse * 0.46), volume * 0.34);
    base = layer(base,mix(pigment,vec3(.86,.95,.81),.22),transmission*.18*diffuse);
    base = layer(base, pigment * 0.16, shadow * 0.20 * volume);
    base = layer(base, mix(pigment,vec3(0.93,1.0,0.91),0.60), specular * volume * 0.55 * tissue_light.z);
    base = layer(base, pigment * 0.24, nucleus * 0.63);
    base = layer(base, mix(pigment,vec3(0.97,1.0,0.87),0.38), nucleus*nucleus*0.31);
    // Внутреннее свечение следует пульсации железы; внешняя граница остаётся мягкой.
    float living_light=0.65+0.35*sin(time*rate+anchor*2.1+kind*1.3);
    float core_halo = (1.0-smoothstep(0.20,0.92,edge))*volume;
    base = layer(base, mix(pigment,vec3(0.93,1.0,0.86),0.20), core_halo * living_light * 0.17);
    base = layer(base, pigment * 1.08, rim * (0.10 + 0.24 * diffuse + 0.06 * living_light));
    if (kind < 0.5) {
        float meniscus = line_mask(length(body+vec2(0.08,-0.10))-0.46,0.055,0.035);
        base = layer(base,vec3(0.86,1.0,0.47),meniscus*0.30*volume);
    } else if (kind < 1.5) {
        float duct = line_mask(body.y-0.09*sin(body.x*5.0),0.075,0.032)
            * (1.0-smoothstep(0.43,0.76,abs(body.x)));
        base = layer(base,vec3(1.0,0.79,0.39),duct*0.42*volume);
    } else {
        float split = line_mask(body.y,0.045,0.035)*(1.0-smoothstep(0.30,0.63,abs(body.x)));
        base = layer(base,vec3(0.27,0.09,0.29),split*0.37*volume);
    }
    base = layer(base, pigment * 1.24, vessel * 0.36 * perfusion);
    base = layer(base, mix(pigment,vec3(1.0),0.28), capillary * 0.31 * perfusion);
    base = layer(base, mix(pigment,vec3(1.0),0.38), branch * 0.24 * perfusion);
    // Две малые вакуоли добавляют глубину, не превращая железу в россыпь точек.
    float vacuole_a = 1.0-smoothstep(0.035,0.085,length(body-vec2(-0.23,0.14)));
    float vacuole_b = 1.0-smoothstep(0.028,0.071,length(body-vec2(0.24,0.13)));
    base = layer(base,pigment*0.34,(vacuole_a*0.30+vacuole_b*0.24)*volume);
    float vacuole_glint = 1.0-smoothstep(0.008,0.027,length(body-vec2(-0.25,0.16)));
    base = layer(base,vec3(1.0),vacuole_glint*0.26*volume);
    return layer(base, vec3(1.0), glint * 0.43);
}

void sample_segment(vec2 p, vec2 a, vec2 b, float index, inout vec3 nearest)
{
    vec2 d = b-a;
    float t = clamp(dot(p-a,d)/max(dot(d,d),0.000001),0.0,1.0);
    vec2 off = p-a-t*d;
    float square = dot(off,off);
    if (square < nearest.x) {
        vec2 normal = vec2(-d.y,d.x) / max(length(d),0.0001);
        nearest = vec3(square,(index+t)/9.0,dot(off,normal));
    }
}

vec4 draw_ribbon()
{
    vec2 p = (var_texcoord0-0.5)*anatomy_mouth.xy;
    vec3 nearest = vec3(64.0,0.0,0.0);
    sample_segment(p, anatomy_shape_12.xy, anatomy_shape_12.zw, 0.0, nearest);
    sample_segment(p, anatomy_shape_12.zw, anatomy_shape_34.xy, 1.0, nearest);
    sample_segment(p, anatomy_shape_34.xy, anatomy_shape_34.zw, 2.0, nearest);
    sample_segment(p, anatomy_shape_34.zw, anatomy_shape_56.xy, 3.0, nearest);
    sample_segment(p, anatomy_shape_56.xy, anatomy_shape_56.zw, 4.0, nearest);
    sample_segment(p, anatomy_shape_56.zw, anatomy_shape_78.xy, 5.0, nearest);
    sample_segment(p, anatomy_shape_78.xy, anatomy_shape_78.zw, 6.0, nearest);
    sample_segment(p, anatomy_shape_78.zw, anatomy_shape_rest.xy, 7.0, nearest);
    sample_segment(p, anatomy_shape_rest.xy, anatomy_shape_rest.zw, 8.0, nearest);
    float t = nearest.y;
    float flash = anatomy_growth.x;
    float blade = flash * smoothstep(0.16,0.76,t);
    float width = anatomy_mouth.z * (mix(0.65,0.055,t*t) + blade*0.52);
    float feather = max(0.006,1.4 / anatomy_mouth.w);
    float taper = smoothstep(0.0,0.09,t) * (1.0-smoothstep(0.92,1.0,t));
    float alpha = (1.0-smoothstep(width-feather,width+feather,sqrt(nearest.x)))*taper;
    float sheen = line_mask(nearest.z-width*0.24,width*0.22,feather)*taper;
    vec4 result = layer(vec4(0.0), anatomy_edge.rgb * mix(0.42,0.68,t), alpha * 0.54);
    result = layer(result, anatomy_edge.rgb * (0.94+0.14*anatomy_edge.a),sheen*(0.46+0.28*anatomy_edge.a));
    float sweep = 1.0-smoothstep(width,width+anatomy_mouth.z+feather,sqrt(nearest.x));
    result = layer(result, anatomy_edge.rgb, sweep*blade*taper*0.48);
    return layer(result, vec3(0.93,1.0,0.81), blade*(0.46*alpha+0.54*sheen));
}

void main()
{
    if (anatomy_growth.w > 0.5) {
        out_fragColor = draw_ribbon()*var_color;
        return;
    }
    vec2 screen = (var_texcoord0*2.0-1.0)*2.10;
    if (dot(screen,screen)>3.75) discard;
    vec2 p = tissue_sample(screen);
    float time = anatomy_action.x;
    float angle = atan(p.y,p.x+0.0001);
    float r = length(p);
    float feather = clamp(1.3*anatomy_mouth.w,0.006,0.05);
    vec2 normal = p / max(0.0001,r);
    float contour = silhouette(normal);
    float membrane = r-contour;
    vec4 result = vec4(0.0);

    // Полупрозрачная цитоплазма под органами. Координаты уже деформированы тканью.
    // Две нерегулярные мягкие области, без периодической сетки и нового прохода.
    float interior = 1.0-smoothstep(-0.22,-0.05,membrane);
    vec2 drift = vec2(sin(time*0.43), cos(time*0.37))*0.065;
    float plasma_a = 1.0-smoothstep(0.04,0.46,length((p+vec2(0.28,-0.18)+drift)*vec2(0.76,1.3)));
    float plasma_b = 1.0-smoothstep(0.05,0.32,length((p-vec2(0.27,0.19)-drift)*vec2(1.2,0.83)));
    result = layer(result, anatomy_body.rgb*0.25, interior*plasma_b*0.045);
    result = layer(result, mix(anatomy_body.rgb,anatomy_edge.rgb,0.46),
        interior*(plasma_a*0.065+plasma_b*0.035));
    // Медленные токи цитоплазмы. Две изгибающиеся области разной плотности;
    // их рисунок прерывается по мере удаления от ядра, а не образует сетку.
    if (interior>0.0) {
        float stream_y=.16*sin(p.x*3.1-time*.64)+.07*sin(p.x*6.1+time*.42);
        float stream=line_mask(p.y-stream_y,.052,.082)*(1.0-smoothstep(.22,.62,abs(p.x)));
        float counter=line_mask(p.y+stream_y+.22,.036,.065)*(1.0-smoothstep(.15,.55,abs(p.x+.12)));
        float moving=.55+.45*sin(p.x*7.0-time*1.5);
        result=layer(result,anatomy_body.rgb*.25,counter*interior*.055);
        result=layer(result,mix(anatomy_body.rgb,anatomy_edge.rgb,.65),stream*interior*(.045+.035*moving));
    }
    // Три небольшие полупрозрачные вакуоли с освещённым краем и тёмным объёмом.
    // Держим их под железами, не вводим новый игровой орган или отдельный узел.
    if (interior > 0.0) for (int i=0; i<3; ++i) {
        float fi=float(i);
        float phase=fi*2.39+time*0.19;
        vec2 center=vec2(cos(fi*2.39+0.8),sin(fi*2.39+0.8))*0.28
            + vec2(cos(phase),sin(phase))*0.033;
        float radius=0.098+fi*0.023;
        vec2 q=(p-center)/radius;
        q*=vec2(1.0+.12*sin(fi*2.39),1.0-.12*sin(fi*2.39));
        if (dot(q,q)>1.21) continue;
        float d=length(q);
        float fill=(1.0-smoothstep(0.70,1.0,d))*interior;
        float edge=line_mask(d-0.82,0.06,0.12)*interior;
        float highlight=(1.0-smoothstep(0.06,0.38,length(q-tissue_light.xy*.36)))*fill;
        result=layer(result,anatomy_body.rgb*0.22,fill*0.14);
        result=layer(result,anatomy_edge.rgb,edge*0.18);
        result=layer(result,mix(anatomy_edge.rgb,vec3(0.92,1.0,0.95),0.45),highlight*0.22);
    }

    // Пищеварительные гранулы движутся от пасти к центральной ткани.
    // Два мягких сигнала, без внешнего эффекта и новых GUI-узлов.
    if (anatomy_process.x > 0.015 && interior > 0.0) {
        for (int j=0;j<2;++j) {
            float u=fract(time*.9+float(j)*.5);
            vec2 center=vec2(mix(.58,-.12,u),.12*sin(u*3.14159+float(j)*3.14));
            vec2 q=(p-center)/vec2(.12,.085);
            float mask=(1.0-smoothstep(.15,1.0,length(q)))*interior;
            result=layer(result,mix(anatomy_edge.rgb,vec3(.98,.77,.39),.45),mask*anatomy_process.x*.44*sin(u*3.14159));
        }
    }
    // Фактическое восстановление HP запускает мягкое заживление мембраны.
    if (anatomy_process.y > .002) {
        float heal_band=line_mask(membrane+.07,.033,.055);
        float heal_wave=.45+.55*pow(max(0.0,cos(angle*3.0-time*5.0)),3.0);
        result=layer(result,vec3(.48,.94,.71),heal_band*heal_wave*min(1.0,anatomy_process.y*4.0));
    }

    if (anatomy_appendages.x > 0.0 && membrane > -0.17) {
        float count = anatomy_appendages.x;
        vec2 sector = radial_cell(angle-anatomy_action.z,count);
        float index = mod(-sector.y,count);
        float has_path = mod(floor(anatomy_lip.w*exp2(-index)),2.0);
        float reach = (0.88+0.047*count+0.12*anatomy_growth.x) * contour;
        float u = clamp((membrane+0.15)/(reach+0.15),0.0,1.0);
        float flex = 0.22*sin(time*4.6-index*1.52+u*6.4)*u*u;
        float pos = (sector.x-flex)*r;
        float width = mix(0.094+0.005*count,0.021,u);
        float envelope = smoothstep(-0.17,-0.081,membrane)
            * (1.0-smoothstep(reach-0.095,reach,membrane)) * (1.0-has_path);
        float flesh = line_mask(pos,width,feather) * envelope;
        float sheen = line_mask(pos+width*0.25,width*.30,feather) * envelope;
        result = layer(result,anatomy_body.rgb*0.61,flesh*.82);
        result = layer(result,anatomy_edge.rgb,sheen*.85);
    }

    if (anatomy_appendages.y > 0.0 && p.x > 0.11) {
        float phase = (angle+1.2)/0.34;
        float index = clamp(floor(phase+0.5),0.0,7.0);
        float u = clamp(membrane*4.0,0.0,1.0);
        float wave = sin(time*12.5-index*.74+u*3.5);
        float center = (0.34*(phase-index)-wave*u*.11)*r;
        float evolved_fan = mod(anatomy_process.w,2.0);
        float reach = 0.19+0.07*wave+min(anatomy_appendages.y,6.0)*0.012+0.07*evolved_fan;
        float mask = smoothstep(-0.09,-0.024,membrane) * (1.0-smoothstep(reach-0.060,reach,membrane));
        result = layer(result,anatomy_edge.rgb,line_mask(center,mix(.024,.008,u),feather)*mask*.76);
    }

    if (anatomy_appendages.z > 0.0 && p.x < -0.03) {
        float sector = angle+step(angle,0.0)*TAU-3.14159265;
        float fiber = floor(sector/.55+.5);
        float curl = sin(time*6.0+membrane*8.6+fiber*1.9);
        float u = clamp((membrane+.1)*1.35,0.0,1.0);
        float axis = (sector-fiber*.55-curl*u*.21)*r;
        float mask = step(abs(fiber),1.0)*smoothstep(-.10,-.03,membrane)*(1.0-smoothstep(.49,.74,membrane));
        result=layer(result,anatomy_edge.rgb,line_mask(axis,mix(.039,.012,u),feather)*mask*.65);
    }

    if (anatomy_appendages.w > 0.0) {
        vec2 sector=radial_cell(angle-anatomy_action.z,8.0);
        float phase=sin(time*4.0+sector.y*2.0);
        float reach=.19+phase*.037;
        float mask=smoothstep(-.07,-.02,membrane)*(1.0-smoothstep(reach-.041,reach,membrane));
        result=layer(result,anatomy_edge.rgb,line_mask(sector.x*r,.019,feather)*mask*.57);
    }

    if (anatomy_ranks.x > 0.0) {
        float count = min(15.0,8.0+anatomy_ranks.x);
        vec2 sector = radial_cell(angle-anatomy_action.z,count);
        // Панцирь читается как ряд выпуклых пластинок с собственным объёмом.
        float irregular=0.92+0.08*cos(sector.y*2.39+anatomy_action.z);
        vec2 plate_uv = vec2((membrane+0.055)*8.5,sector.x*4.2*irregular);
        float plate = length(plate_uv);
        float shell = 1.0-smoothstep(0.78,1.04,plate);
        vec2 plate_light=vec2(dot(tissue_light.xy,normal),dot(tissue_light.xy,vec2(-normal.y,normal.x)));
        float dome = 1.0-smoothstep(0.12,0.92,length(plate_uv-plate_light*0.24));
        float ridge = line_mask(plate-0.84,0.09,0.09);
        result = layer(result, anatomy_body.rgb*0.25, shell*0.45);
        result = layer(result, mix(anatomy_body.rgb,anatomy_edge.rgb,0.65), dome*shell*0.43);
        result = layer(result, anatomy_edge.rgb, ridge*0.35);
    }

    if (anatomy_ranks.y > 0.0) {
        vec2 sector = radial_cell(angle - 0.17, min(12.0, 5.0 + anatomy_ranks.y));
        float reach = 0.32 + 0.06 * cos(sector.y * 3.4) + min(anatomy_ranks.y, 8.0) * 0.014;
        float u = clamp((membrane + 0.085) / reach, 0.0, 1.0);
        float envelope = smoothstep(-0.11, -0.06, membrane) * (1.0 - smoothstep(reach - 0.045, reach, membrane));
        float center = sector.x * r - u * u * 0.055;
        float barb = line_mask(center, (1.0 - u) * 0.074, feather) * envelope;
        result = layer(result, vec3(0.60, 0.41, 0.21), barb * 0.88);
        float sheen = line_mask(center + 0.012, 0.019 * (1.0 - u * 0.5), feather) * envelope;
        result = layer(result, vec3(0.98, 0.76, 0.47), sheen * 0.88);
    }

    if (anatomy_glands.x > 0.0) {
        result = gland(result, p, angle, 3.0 + anatomy_growth.y * 3.0, 0.75 + anatomy_action.z, 0.69,
            min(0.18+0.008*anatomy_glands.x, contour * 0.31), mix(vec3(0.68,0.85,0.40), vec3(0.89,1.0,0.60),anatomy_action.w), time,0.0);
    }
    if (anatomy_glands.y > 0.0) {
        result = gland(result, p, angle, 4.0, 1.59 + anatomy_action.z, 0.54,
            min(0.145, contour * 0.23), vec3(0.96,0.68,0.39), time,1.0);
    }
    if (anatomy_glands.z > 0.0) {
        result = gland(result, p, angle, 3.0 + anatomy_growth.z * 3.0, 1.88 + anatomy_action.z, 0.76,
            min(0.17, contour * 0.24), vec3(0.82,0.51,0.72) + vec3(0.03,0.07,0.05)*min(3.0,anatomy_barrier.w), time,2.0);
    }

    // The front is a pliant pair of lips over the working throat. Both are
    // evaluated in the same deformed membrane coordinates as the organs.
    float aperture = anatomy_action.y;
    float across = p.y / max(0.01,anatomy_mouth.y);
    if (abs(across) <= 1.075) {
        float arch = pow(max(0.0,1.0-across*across),0.47);
        float depth = anatomy_mouth.x - 0.044*across*across;
        float upper = depth + anatomy_mouth.z * arch * 0.38;
        float lower = depth - anatomy_mouth.z * arch * 1.42;
        float fade = 1.0-smoothstep(0.87,1.07,abs(across));
        float throat = smoothstep(lower-feather,lower+feather,p.x)
            * (1.0-smoothstep(upper-feather,upper+feather,p.x))*fade;
        float chamber = smoothstep(lower-0.048,lower-0.012,p.x)
            * (1.0-smoothstep(upper+0.01,upper+0.064,p.x))*fade;
        float front_lip=line_mask(p.x-upper,0.024+0.022*aperture,feather)*fade;
        float rear_lip=line_mask(p.x-lower,0.024+0.025*aperture,feather)*fade;
        float hunt_charge=clamp(max(anatomy_hunt.x,anatomy_hunt.y),0.0,1.0);
        vec3 lip_pigment=mix(anatomy_lip.rgb,vec3(1.0,0.045,0.018),hunt_charge);
        result=layer(result,anatomy_body.rgb*0.55,chamber*0.72);
        result=layer(result,vec3(0.026,0.033,0.044),throat*0.94);
        result=layer(result,lip_pigment,(front_lip*0.58+rear_lip*0.46)*(0.76+aperture*0.24));
        result=layer(result,vec3(1.0,0.045,0.018),(front_lip*0.42+rear_lip*0.30)*hunt_charge*0.72);
        float teeth = smoothstep(0.6,0.94,cos(across*(18.0+min(5.0,anatomy_ranks.z))));
        result=layer(result,mix(lip_pigment,vec3(1.0,0.78,0.55),0.68),
            teeth*throat*line_mask(p.x-upper+0.026,0.022,feather)*step(1.0,anatomy_ranks.z)*aperture);
    }

    // Высшие формы: живой свет внутри мембраны только на время реальной способности.
    if (anatomy_ultimate.x > 0.0) {
        // Ярость: горячие мышечные волокна, ориентированные к пасти.
        float folds=.40+.60*pow(max(0.0,cos(angle*4.0-time*4.0)),3.0);
        float forward=.45+.55*smoothstep(-.4,.8,normal.x);
        float fiber=line_mask(membrane+.21+.045*sin(angle*5.0-time*3.0),.046,.048);
        result=layer(result,vec3(.55,.14,.08),fiber*folds*anatomy_ultimate.x*.44);
        result=layer(result,vec3(1.0,.62,.34),line_mask(membrane+.035,.038,.045)*folds*forward*anatomy_ultimate.x*.88);
    }
    if (anatomy_ultimate.y > 0.0) {
        // Осмотический кокон: плотный внешний и мягкий внутренний слои.
        float flow=.60+.40*sin(angle*3.0+time*2.7);
        float shell=line_mask(membrane-.045-.028*sin(angle*5.0+time),.038,.05);
        result=layer(result,vec3(.25,.55,.28),shell*anatomy_ultimate.y*.22);
        result=layer(result,vec3(.67,.94,.46),line_mask(membrane+.16,.034,.048)*flow*anatomy_ultimate.y*.35);
    }
    if (anatomy_ultimate.z > 0.0) {
        // Рой: ритмически возбуждающиеся узлы с тонкими связями в мембране.
        float nodes=pow(max(0.0,cos(angle*6.0+time*1.8)),5.0);
        float arc=line_mask(membrane+.10+.025*sin(angle*6.0),.015,.035);
        result=layer(result,vec3(.43,.36,.78),arc*anatomy_ultimate.z*.36);
        result=layer(result,vec3(.73,.57,.99),line_mask(membrane+.08,.06,.05)*nodes*anatomy_ultimate.z*.79);
    }
    if (anatomy_ultimate.w > 0.0) {
        // Инстинкт выживания — прохладная волна восстановления, не ярость.
        float wave=.35+.65*max(0.0,cos(angle*3.0-time*3.4));
        result=layer(result,vec3(.53,.96,.78),line_mask(membrane+.045,.032,.045)*wave*anatomy_ultimate.w*.62);
    } else if (anatomy_ultimate.w < 0.0) {
        // Бастион: плотные наружные сегменты, различимые отдельно от роя.
        float plates=.35+.65*smoothstep(-.25,.42,cos(angle*8.0+.22*sin(angle*3.0)));
        result=layer(result,vec3(.65,.59,.94),line_mask(membrane-.06,.038,.045)*plates*(-anatomy_ultimate.w)*.68);
    }
    if (anatomy_ranks.w > 0.0) {
        float pulse = 0.5 + 0.5*sin(time*5.0-r*14.0);
        result = layer(result,anatomy_edge.rgb,line_mask(membrane+0.13,0.013,feather)*pulse*0.31);
    }

    if (anatomy_glands.w > 0.0) {
        float block = anatomy_barrier.x;
        float charge = min(1.0,anatomy_glands.w*0.3);
        float curl = 0.055 * sin(angle * 4.0 + time * 2.0);
        float rim = membrane - 0.13 - curl - block * 0.14;
        float evolved_shell = step(1.5,anatomy_process.w);
        float shield = line_mask(rim, 0.025 + 0.027 * block + .014*evolved_shell, feather * 1.7);
        float segments = 0.44 + 0.56 * smoothstep(-0.75, 0.62, cos(angle * 5.0 + 0.7));
        result = layer(result, vec3(0.55, 0.89, 0.96), shield * segments * (0.045 + 0.10 * charge + 0.62 * block + .045*evolved_shell));
    }

    if (anatomy_body.w > 0.0) {
        float distress = anatomy_body.w;
        float wounds = smoothstep(0.45, 0.90, sin(angle * 3.0 + sin(angle * 2.0) * 0.8) + 0.25 * sin(angle * 11.0));
        float depth = line_mask(membrane + 0.12, 0.070 + 0.045 * distress, 0.062);
        float perfusion = 0.69 + 0.31 * sin(time * 7.0 + angle * 2.0);
        result = layer(result, vec3(0.60, 0.23, 0.32), wounds * depth * perfusion * distress * 0.78);
    }

    // Мягкое объёмное освещение поверх тканевой основы: верхняя левая
    // полусфера получает влажный блик, нижняя правая — широкую контактную тень.
    // Слабая интенсивность сохраняет читаемость исходной текстуры и органов.
    float body_inside = 1.0 - smoothstep(-feather, feather, membrane);
    float body_edge = smoothstep(-0.25, -0.015, membrane) * body_inside;
    vec2 light_dir = tissue_light.xy;
    float light_facing = max(0.0, dot(normal, light_dir));
    float core = 1.0 - smoothstep(0.12, 0.96, r / max(0.01, contour));
    float soft_shadow = smoothstep(-0.62, 0.34, dot(normal, -light_dir));
    float broad_glow = pow(light_facing, 1.7) * (0.35 + 0.65 * core);
    float wet_glint = pow(light_facing, 8.0) * body_edge;
    float underside = soft_shadow * (0.30 + 0.70 * body_edge);
    // Свет следует пигменту семейства; не перекрашивает все формы в зелёный.
    result = layer(result, mix(anatomy_body.rgb,anatomy_edge.rgb,0.38), body_inside * (0.008 + broad_glow * 0.024));
    result = layer(result, anatomy_body.rgb*0.22, body_inside * underside * 0.065);
    result = layer(result, mix(anatomy_edge.rgb,vec3(0.94,1.0,0.96),0.45), wet_glint * 0.065 * tissue_light.z);
    out_fragColor = result * var_color;
}
