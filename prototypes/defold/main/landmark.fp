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
        p /= 0.57;
    }
    float pulse = 1.0+0.025*sin(time*1.65+phase);
    p /= pulse;
    float r = length(p);
    float theta = atan(p.y,p.x+0.00001);
    float lobes = colony ? 8.0 : parasite ? 5.0 : kind < 0.5 ? 6.0 : 4.0;
    float shape = 0.72 + (parasite ? 0.12 : 0.07)*cos(theta*lobes+phase)
        + 0.045*sin(theta*3.0-phase);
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
    vec2 anchor = vec2(cos(sector),sin(sector))*(colony?0.47:0.43);
    float vesicle = length((p-anchor)/vec2(0.20,0.18));
    float capsule = (1.0-smoothstep(0.76,1.05,vesicle))*body;
    float capsuleLight = 1.0-smoothstep(0.02,0.79,length((p-anchor+vec2(0.035,-0.04))/0.17));
    result = over(result,tint*0.35,capsule*0.70*alive);
    result = over(result,mix(tint,core,0.26),capsuleLight*capsule*0.87*alive);
    result = over(result,core,band(vesicle,0.78,0.055,0.11)*body*0.43*alive);
    float glint = 1.0-smoothstep(0.025,0.062,length(p-anchor+vec2(0.055,-0.055)));
    result = over(result,vec3(0.98,1.0,0.96),glint*body*0.55*alive);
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
