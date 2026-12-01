#version 140

in highp vec2 var_texcoord0;
in mediump vec4 var_color;
out vec4 out_fragColor;

uniform fs_uniforms {
    // x: тип (геном, питание, паразит, колония); y: использовано;
    // z: время; w: постоянная фаза объекта.
    mediump vec4 landmark_style;
};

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
    vec3 tint = kind < 0.5 ? vec3(0.54,0.30,0.86)
        : kind < 1.5 ? vec3(0.28,0.72,0.36)
        : parasite ? vec3(0.81,0.26,0.37) : vec3(0.21,0.64,0.58);
    vec3 core = kind < 0.5 ? vec3(0.88,0.70,1.0)
        : kind < 1.5 ? vec3(0.95,0.95,0.45)
        : parasite ? vec3(1.0,0.59,0.24) : vec3(0.66,1.0,0.88);
    float radius = length(p);
    vec4 result = vec4(0.0);
    if (colony) {
        // Тонкая граница территории, отдельно от объёмного центра колонии.
        result = over(result,tint,band(radius,0.94,0.007,0.012)*0.20);
        p /= 0.63;
    }
    float pulse = 1.0+0.025*sin(time*1.65+phase);
    p /= pulse;
    float r = length(p);
    float theta = atan(p.y,p.x+0.00001);
    // У каждого типа своя анатомия: ДНК-узел, питательные камеры,
    // паразитический венец или многоклеточная колония.
    float lobes = colony ? 9.0 : parasite ? 5.0 : 6.0;
    float thorn = parasite ? pow(max(0.0,cos(theta*5.0+phase)),12.0) : 0.0;
    float shape = 0.72 + (parasite ? 0.12 : 0.07)*cos(theta*lobes+phase)
        + 0.045*sin(theta*3.0-phase) + 0.025*sin(theta*7.0+phase*1.7);
    if (parasite) shape += 0.17*thorn;
    if (used > 0.5) shape *= 0.72;
    float edge = r/max(shape,0.01);
    float body = 1.0-smoothstep(0.96,1.025,edge);
    float light = clamp(0.45+0.50*sqrt(max(0.0,1.0-edge*edge))
        + dot(p,vec2(-0.28,0.34)),0.12,1.0);
    float alive = 1.0-used*0.62;
    vec3 flesh = mix(vec3(0.035,0.065,0.09),tint,0.25+light*0.70);
    result = over(result,tint*0.58,(1.0-smoothstep(0.9,1.29,edge))*0.23*alive);
    result = over(result,flesh,body*(0.78+0.20*alive));
    // Мягкие складки и отдельные округлые капсулы по периферии.
    float cellAngle = theta+phase/lobes;
    float sector = floor(cellAngle*lobes/TAU+0.5)*TAU/lobes-phase/lobes;
    vec2 anchor = vec2(cos(sector),sin(sector))*(colony?0.50:0.43);
    vec2 capsule_size = colony ? vec2(0.18,0.16)
        : kind < 1.5 ? vec2(0.17,0.15) : vec2(0.20,0.18);
    float vesicle = length((p-anchor)/capsule_size);
    float capsule = (1.0-smoothstep(0.76,1.05,vesicle))*body;
    float capsuleLight = 1.0-smoothstep(0.02,0.79,length((p-anchor+vec2(0.035,-0.04))/0.17));
    result = over(result,tint*0.35,capsule*0.70*alive);
    result = over(result,mix(tint,core,0.26),capsuleLight*capsule*0.87*alive);
    result = over(result,core,band(vesicle,0.78,0.055,0.11)*body*0.43*alive);
    float glint = 1.0-smoothstep(0.025,0.062,length(p-anchor+vec2(0.055,-0.055)));
    result = over(result,vec3(0.98,1.0,0.96),glint*body*0.55*alive);

    if (colony) {
        // Тонкие цитоплазматические каналы соединяют клетки с общим ядром.
        float along = clamp(dot(p,anchor)/max(dot(anchor,anchor),0.001),0.0,1.0);
        vec2 nearest = anchor*along;
        float channel = (1.0-smoothstep(0.012,0.034,length(p-nearest)))
            * smoothstep(0.24,0.38,along) * body;
        float travel = fract(time*0.18+phase*0.07);
        float signal = 1.0-smoothstep(0.025,0.085,abs(along-travel));
        result = over(result,tint*0.78,channel*0.28*alive);
        result = over(result,vec3(0.88,1.0,0.91),channel*signal*0.52*alive);
    } else if (kind < 0.5) {
        // Двойная спираль — визуальная подпись геномного гнезда.
        float twist = theta*2.0+r*19.0+phase;
        float helix = smoothstep(0.29,0.38,r)*(1.0-smoothstep(0.63,0.71,r))*body;
        float strand_a = line_mask(sin(twist)*0.078,0.0,0.014)*helix;
        float strand_b = line_mask(cos(twist)*0.078,0.0,0.014)*helix;
        float rungs = pow(max(0.0,cos(twist*2.0)),14.0)*band(r,0.47,0.11,0.025)*body;
        result = over(result,core,strand_a*0.60*alive);
        result = over(result,vec3(0.96,0.86,1.0),strand_b*0.56*alive);
        result = over(result,vec3(1.0,0.98,0.88),rungs*0.30*alive);
    } else if (kind < 1.5) {
        // Питательные гранулы собираются в отдельный светящийся венец.
        float beads = pow(max(0.0,cos(theta*6.0+phase)),18.0)
            * band(r,0.43,0.045,0.045)*body;
        result = over(result,vec3(1.0,0.97,0.63),beads*0.72*alive);
    } else if (parasite) {
        // Пульсирующие красно-янтарные жилы подчёркивают опасный очаг.
        float veins = line_mask(sin(theta*5.0+phase+r*5.0)*0.085,0.0,0.018)
            * smoothstep(0.34,0.49,r)*(1.0-smoothstep(0.72,0.86,r))*body;
        float beat = 0.72+0.28*sin(time*3.4-phase+r*8.0);
        result = over(result,core,veins*0.42*beat*alive);
    }
    // Внутренний узел отличается от периферических клеток.
    float nucleus = r/(parasite?0.24:0.29);
    result = over(result,tint*0.20,(1.0-smoothstep(0.80,1.16,nucleus))*body*0.85*alive);
    result = over(result,core,(1.0-smoothstep(0.15,0.83,nucleus))*body*0.88*alive);
    float inner = length(p+vec2(0.075,-0.065));
    result = over(result,vec3(1.0,0.98,0.83),(1.0-smoothstep(0.025,0.12,inner))*body*0.48*alive);
    float membrane = band(edge,0.94,0.025,0.034);
    result = over(result,mix(tint,core,0.55),membrane*(0.40+0.40*light)*alive);
    float highlight = band(edge,0.87,0.015,0.025)*smoothstep(0.25,0.92,light);
    result = over(result,core,highlight*0.54*alive);
    out_fragColor = result*var_color;
}
