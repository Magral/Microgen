#version 140

in highp vec2 var_texcoord0;
in mediump vec4 var_color;
out vec4 out_fragColor;

uniform fs_uniforms {
    // x: тип (геном, питание, паразит, колония); y: использовано;
    // z: время; w: постоянная фаза объекта.
    mediump vec4 landmark_style;
};

#include "/visual_core/materials/noise.glsl"
const float TAU = 6.28318530718;

vec4 over(vec4 base, vec3 pigment, float alpha) {
    alpha = clamp(alpha,0.0,1.0);
    return vec4(clamp(pigment,0.0,1.0)*alpha,alpha) + base*(1.0-alpha);
}
float band(float x, float center, float width, float feather) {
    return 1.0-smoothstep(width,width+feather,abs(x-center));
}
float line_mask(float signed_distance, float width, float feather) {
    return 1.0-smoothstep(width,width+feather,abs(signed_distance));
}

void main() {
    vec2 p = (var_texcoord0*2.0-1.0);
    float kind = landmark_style.x;
    float used = landmark_style.y;
    float phase = landmark_style.w;
    float time = landmark_style.z;
    bool colony = kind > 2.5;
    bool parasite = kind > 1.5 && !colony;
    vec3 tint = colony
        ? (kind < 3.5 ? vec3(0.21,0.64,0.58)
            : kind < 4.5 ? vec3(0.43,0.62,0.25) : kind < 5.5 ? vec3(0.66,0.34,0.58) : vec3(0.38,0.40,0.83))
        : kind < 0.5 ? vec3(0.54,0.30,0.86)
        : kind < 1.5 ? vec3(0.28,0.72,0.36)
        : parasite ? vec3(0.81,0.26,0.37) : vec3(0.21,0.64,0.58);
    vec3 core = colony
        ? (kind < 3.5 ? vec3(0.66,1.0,0.88)
            : kind < 4.5 ? vec3(0.91,0.98,0.52) : kind < 5.5 ? vec3(1.0,0.73,0.88) : vec3(0.79,0.86,1.0))
        : kind < 0.5 ? vec3(0.88,0.70,1.0)
        : kind < 1.5 ? vec3(0.95,0.95,0.45)
        : parasite ? vec3(1.0,0.59,0.24) : vec3(0.66,1.0,0.88);
    // Отработанное гнездо остаётся узнаваемым, но теряет живое свечение.
    tint = mix(tint,vec3(0.27,0.30,0.33),used*0.68);
    core = mix(core,vec3(0.31,0.33,0.36),used*0.86);
    float radius = length(p);
    vec4 result = vec4(0.0);
    if (colony) {
        // Мягкая среда колонии: органическая переходная зона вместо
        // идеально круглой линии, напоминающей интерфейсный маркер.
        float outer_angle = atan(p.y,p.x+0.00001);
        float outer = radius/(0.91+0.025*sin(outer_angle*5.0+phase)
            +0.018*cos(outer_angle*3.0-phase));
        float haze = smoothstep(0.63,0.87,outer)*(1.0-smoothstep(0.94,1.06,outer));
        result = over(result,tint*0.54,haze*0.13);
        result = over(result,tint,band(outer,0.98,0.009,0.022)*0.24);
        p /= 0.63;
    }
    float pulse = 1.0+0.025*sin(time*1.65+phase);
    p /= pulse;
    // Колония имеет собственную асимметричную форму, а не правильный цветок.
    if (colony) {
        p.x *= 0.88;
        p.y += 0.095*sin(p.x*3.1+phase);
    }
    float r = length(p);
    if (r > 1.40) { out_fragColor=result*var_color; return; }
    float theta = atan(p.y,p.x+0.00001);
    // У каждого типа своя анатомия: ДНК-узел, питательные камеры,
    // паразитический венец или многоклеточная колония.
    float lobes = colony ? (kind < 3.5 ? 9.0 : kind < 4.5 ? 7.0 : kind < 5.5 ? 11.0 : 5.0)
        : parasite ? 5.0 : 6.0;
    float thorn = parasite ? pow(max(0.0,cos(theta*5.0+phase)),12.0) : 0.0;
    float shape = 0.72 + (parasite ? 0.12 : 0.07)*cos(theta*lobes+phase)
        + 0.045*sin(theta*3.0-phase) + 0.025*sin(theta*7.0+phase*1.7);
    if (colony) {
        float variant=clamp(kind-3.0,0.0,3.0);
        shape += (0.08+0.018*variant)*cos(theta*(2.0+variant)-phase)
            +(0.05+0.012*variant)*sin(theta*(4.0-variant)+phase);
    }
    if (kind < 0.5) shape += 0.085*cos(theta*2.0+phase);
    if (parasite) shape += 0.23*thorn;
    // Неповторяющиеся складки, зависящие от seed и расположения объекта.
    shape += 0.055*sin(theta*2.0+phase*1.3)+0.035*cos(theta*3.0-phase*2.1);
    if (used > 0.5) shape *= 0.86;
    float edge = r/max(shape,0.01);
    float body = 1.0-smoothstep(0.96,1.025,edge);
    float light = clamp(0.45+0.50*sqrt(max(0.0,1.0-edge*edge))
        + dot(p,vec2(-0.28,0.34)),0.12,1.0);
    float alive = 1.0-used*0.48;
    float texture_depth=value_noise(p*5.2+vec2(phase,phase*.6));
    // Плотность матрикса меняется внутри тела, а наружная мембрана
    // пропускает свет мягче. Один уже существующий шумовой образец.
    float matrix=smoothstep(.26,.74,texture_depth);
    float shallow=smoothstep(.70,.96,edge)*body;
    vec3 flesh = mix(vec3(0.026,0.048,0.065),tint,clamp(0.15+light*0.69+matrix*.22,0.0,1.0));
    flesh=mix(flesh,core*.64,shallow*.19*light);
    result = over(result,tint*0.58,(1.0-smoothstep(0.9,1.29,edge))*0.23*alive);
    result = over(result,flesh,body*(0.26+0.19*alive));
    if (parasite) {
        // Пять янтарных шипов видны и на тёмном фоне биома, и поверх ауры.
        float spine = pow(max(0.0,cos(theta*5.0+phase)),18.0)
            * smoothstep(0.54,0.68,r)*(1.0-smoothstep(0.84,0.99,r))*alive;
        result = over(result,vec3(1.0,0.72,0.39),spine*0.78);
    }
    // Мягкие складки и отдельные округлые капсулы по периферии.
    float cellAngle = theta+phase/lobes;
    float sector = floor(cellAngle*lobes/TAU+0.5)*TAU/lobes-phase/lobes;
    float cell_variation = 0.065*cos(sector*3.0+phase)+0.035*sin(sector*2.0-phase);
    vec2 anchor = vec2(cos(sector),sin(sector))*((colony?0.50:0.43)+cell_variation);
    vec2 colony_shape = kind < 3.5 ? vec2(1.0,1.0)
        : kind < 4.5 ? vec2(1.18,0.88) : kind < 5.5 ? vec2(0.90,1.15) : vec2(1.30,0.72);
    vec2 capsule_size = colony ? vec2(0.20,0.18)*colony_shape*(1.0+0.18*sin(sector*2.0-phase))
        : kind < 1.5 ? vec2(0.17,0.15) : vec2(0.20,0.18);
    capsule_size *= 0.83+0.24*(0.5+0.5*sin(sector*2.7+phase));
    vec2 cell_local=(p-anchor)/capsule_size;
    float vesicle = length(cell_local);
    float capsule = (1.0-smoothstep(0.76,1.05,vesicle))*body;
    float capsuleLight = 1.0-smoothstep(0.02,0.94,length(cell_local+vec2(0.25,-0.30)));
    float dome=sqrt(max(0.0,1.0-vesicle*vesicle));
    float inner_shadow=smoothstep(.30,.88,vesicle)*capsule;
    result = over(result,tint*0.21,capsule*0.35*alive);
    result = over(result,mix(tint,core,0.30),capsuleLight*capsule*(.24+.28*dome)*alive);
    result = over(result,tint*.34,inner_shadow*.26*alive);
    result = over(result,core,band(vesicle,0.84,0.045,0.10)*body*(.20+.28*capsuleLight)*alive);
    float glint = 1.0-smoothstep(0.025,0.080,length(p-anchor+vec2(0.055,-0.055)));
    result = over(result,vec3(0.98,1.0,0.96),glint*body*0.34*alive);
    if (colony) {
        // Каждая периферическая клетка получает собственное тёмное ядро.
        float satellite = length((p-anchor+vec2(0.014,-0.020))/capsule_size);
        float satellite_core = (1.0-smoothstep(0.20,0.43,satellite))*body;
        result = over(result,vec3(0.055,0.24,0.23),satellite_core*0.41);
        result = over(result,core,(1.0-smoothstep(0.08,0.24,satellite))*body*0.37);
    }

    if (colony) {
        // Тонкие цитоплазматические каналы соединяют клетки с общим ядром.
        float along = clamp(dot(p,anchor)/max(dot(anchor,anchor),0.001),0.0,1.0);
        vec2 nearest = anchor*along;
        float channel = (1.0-smoothstep(0.020,0.052,length(p-nearest)))
            * smoothstep(0.20,0.35,along) * body;
        float travel = fract(time*0.18+phase*0.07);
        float signal = 1.0-smoothstep(0.035,0.11,abs(along-travel));
        result = over(result,tint*0.78,channel*0.42*alive);
        result = over(result,vec3(0.88,1.0,0.91),channel*signal*0.72*alive);
    } else if (kind < 0.5) {
        // Двойная спираль — визуальная подпись геномного гнезда.
        float twist = theta*2.0+r*19.0+phase;
        float helix = smoothstep(0.20,0.33,r)*(1.0-smoothstep(0.70,0.82,r))*body;
        float strand_a = line_mask(sin(twist)*0.12,0.0,0.022)*helix;
        float strand_b = line_mask(cos(twist)*0.12,0.0,0.022)*helix;
        float rungs = pow(max(0.0,cos(twist*2.0)),12.0)*band(r,0.49,0.15,0.035)*body;
        result = over(result,core,strand_a*0.82*alive);
        result = over(result,vec3(0.96,0.86,1.0),strand_b*0.76*alive);
        result = over(result,vec3(1.0,0.98,0.88),rungs*0.48*alive);
    } else if (kind < 1.5) {
        // Питательные гранулы собираются в отдельный светящийся венец.
        float beads = pow(max(0.0,cos(theta*6.0+phase)),22.0)
            * band(r,0.46,0.058,0.052)*body;
        float bead_halo = pow(max(0.0,cos(theta*6.0+phase)),10.0)
            * band(r,0.46,0.12,0.06)*body;
        result = over(result,vec3(1.0,0.82,0.34),bead_halo*0.28*alive);
        result = over(result,vec3(1.0,0.97,0.63),beads*0.92*alive);
    } else if (parasite) {
        // Пульсирующие красно-янтарные жилы подчёркивают опасный очаг.
        float veins = line_mask(sin(theta*5.0+phase+r*5.0)*0.10,0.0,0.024)
            * smoothstep(0.30,0.46,r)*(1.0-smoothstep(0.76,0.90,r))*body;
        float beat = 0.64+0.36*sin(time*3.4-phase+r*8.0);
        result = over(result,core,veins*0.66*beat*alive);
    }
    // Внутренний узел отличается от периферических клеток.
    vec2 nucleus_center=vec2(cos(phase),sin(phase))*.065;
    float nucleus = length((p-nucleus_center)*vec2(.92,1.08))/(parasite?0.24:0.29);
    result = over(result,tint*0.20,(1.0-smoothstep(0.80,1.16,nucleus))*body*0.49*alive);
    result = over(result,core,(1.0-smoothstep(0.15,0.83,nucleus))*body*0.53*alive);
    float inner = length(p+vec2(0.075,-0.065));
    result = over(result,vec3(1.0,0.98,0.83),(1.0-smoothstep(0.025,0.12,inner))*body*0.48*alive);
    if (kind < 0.5 && used < 0.5) {
        // ДНК в центре: две противоположные волны с поперечными связями.
        // Крупный знак читается при обычном игровом масштабе.
        vec2 q = vec2(p.x*0.90+p.y*0.44,-p.x*0.44+p.y*0.90);
        float cavity = 1.0-smoothstep(0.33,0.46,length(q/vec2(0.72,1.15)));
        result = over(result,vec3(0.095,0.055,0.20),cavity*0.94*body);
        float amp = 0.105*sin(q.y*13.0+phase);
        float ends = 1.0-smoothstep(0.33,0.44,abs(q.y));
        float strands = max(line_mask(q.x-amp,0.020,0.013),line_mask(q.x+amp,0.020,0.013));
        float ladder = line_mask(sin(q.y*33.0+phase)*0.08,0.012,0.014)
            * (1.0-smoothstep(abs(amp),abs(amp)+0.025,abs(q.x)));
        result = over(result,vec3(0.74,0.55,0.96),ladder*ends*body*0.84);
        result = over(result,vec3(0.93,0.85,1.0),strands*ends*body*0.95);
    }
    if (used > 0.5) {
        // Пустая оболочка и погасшее ядро вместо светящегося ресурса.
        result = over(result,vec3(0.075,0.092,0.12),
            (1.0-smoothstep(0.15,0.35,r))*body*0.83);
    }
    float membrane = band(edge,0.94,0.025,0.034);
    result = over(result,mix(tint,core,0.55),membrane*(0.15+0.36*light)*alive);
    float highlight = band(edge,0.87,0.015,0.025)*smoothstep(0.25,0.92,light);
    result = over(result,core,highlight*0.35*alive);
    out_fragColor = result*var_color;
}
