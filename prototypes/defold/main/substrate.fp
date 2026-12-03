#version 140
in highp vec2 var_texcoord0;
in mediump vec4 var_color;
out vec4 out_fragColor;
uniform fs_uniforms {
    // x: тип (стенка, грунт, грунт с волокном, волокно);
    // y: биом; z,w: постоянная фаза и вариант.
    mediump vec4 substrate_style;
    highp vec4 wall_center;
    highp vec4 wall_plane_1;
    highp vec4 wall_plane_2;
    highp vec4 wall_plane_3;
    highp vec4 wall_plane_4;
    highp vec4 wall_plane_5;
    highp vec4 wall_plane_6;
    highp vec4 wall_plane_7;
    highp vec4 wall_plane_8;
};
#include "/visual_core/materials/noise.glsl"

// Все слои прозрачной ткани используют premultiplied alpha.
vec4 wall_over(vec4 base,vec3 color,float a) {
    a=clamp(a,0.0,1.0);
    return vec4(clamp(color,0.0,1.0)*a,a)+base*(1.0-a);
}
void wall_edge(vec2 q,vec4 plane,inout float distance,inout vec2 normal,inout float exposed) {
    float d=plane.z-dot(q,plane.xy);
    if (d<distance) {distance=d;normal=plane.xy;exposed=plane.w;}
}
vec4 wall_organelle(vec4 base,vec2 q,vec3 pigment,vec2 light,float strength) {
    float rr=dot(q,q);
    if (rr>1.08) return base;
    float r=sqrt(rr), dome=sqrt(max(0.0,1.0-rr));
    float fill=1.0-smoothstep(.86,1.03,r);
    vec3 n=normalize(vec3(q,max(.045,dome)));
    vec3 l=normalize(vec3(light*.78,.74));
    float diffuse=max(0.0,dot(n,l));
    float spec=pow(max(0.0,dot(n,normalize(l+vec3(0,0,1)))),36.0);
    base=wall_over(base,pigment*(.39+.65*diffuse),fill*strength*(.23+.38*dome));
    base=wall_over(base,mix(pigment,vec3(.76,.88,.95),.52),pow(1.0-dome,2.4)*fill*strength*.46);
    return wall_over(base,vec3(.95,.98,1.0),spec*fill*strength*.62);
}
vec4 wall_cell(vec2 p,float biome,float phase,vec2 seed) {
    // Одинаковая деформация по обе стороны общей мембраны.
    highp vec2 world=wall_center.zw+p*(104.0/110.0);
    vec2 warp=vec2(sin(world.y*3.1+sin(world.x*1.7)),
                   sin(world.x*2.9+cos(world.y*1.9)))*.023;
    vec2 q=p-wall_center.xy+warp;
    float aa=clamp((abs(dFdx(p.x))+abs(dFdy(p.y)))*.64,.004,.045);
    if (max(abs(p.x),abs(p.y))>.94) return vec4(0.0);
    float d=10.0,exposed=0.0;
    vec2 normal=vec2(0,1);
    wall_edge(q,wall_plane_1,d,normal,exposed);
    wall_edge(q,wall_plane_2,d,normal,exposed);
    wall_edge(q,wall_plane_3,d,normal,exposed);
    wall_edge(q,wall_plane_4,d,normal,exposed);
    wall_edge(q,wall_plane_5,d,normal,exposed);
    wall_edge(q,wall_plane_6,d,normal,exposed);
    wall_edge(q,wall_plane_7,d,normal,exposed);
    wall_edge(q,wall_plane_8,d,normal,exposed);
    // Малый нахлёст мембран убирает щели при сглаживании.
    float coverage=1.0-smoothstep(-aa,aa,-d-.009);
    if (coverage<=0.0) return vec4(0.0);
    float depth=max(0.0,d);
    vec2 light=normalize(vec2(-.56,.83));
    float facing=dot(normal,light);
    float granular=value_noise(q*8.0+seed);
    float dome=smoothstep(.0,.42,depth);
    vec3 water=mix(vec3(.18,.48,.54),vec3(.31,.48,.31),biome);
    vec4 result=wall_over(vec4(0.0),water*(.68+.35*dome+.15*granular),.25+.08*dome+.055*granular);
    // Собственное ядро с неоднородным хроматином.
    vec2 drift=vec2(sin(phase*1.3),cos(phase*.9))*.065;
    vec2 nq=(q-drift)/vec2(.195,.17);
    if (dot(nq,nq)<1.08) {
        float detail=value_noise(nq*5.2+seed);
        float strands=value_noise(nq*13.0+detail*2.0);
        vec3 violet=mix(vec3(.30,.16,.49),vec3(.78,.50,.88),detail);
        violet=mix(violet,vec3(.83,.69,.92),(1.0-smoothstep(.035,.18,abs(strands-.51)))*.30);
        result=wall_organelle(result,nq,violet,light,.94);
    }
    result=wall_organelle(result,(q-vec2(.23,-.16))/vec2(.115,.095),
        mix(vec3(.32,.68,.70),vec3(.49,.65,.30),biome),light,.65);
    result=wall_organelle(result,(q-vec2(-.23,.18))/vec2(.095,.12),vec3(.66,.69,.31),light,.59);
    vec2 uv=q*17.0+seed;
    vec2 id=floor(uv);
    float rnd=lattice(id);
    vec2 offset=vec2(rnd,lattice(id+vec2(13,31)));
    vec2 g=(fract(uv)-mix(vec2(.26),vec2(.74),offset))/mix(.10,.39,rnd*rnd);
    if (rnd>.25 && dot(g,g)<1.08) {
        result=wall_organelle(result,g,mix(vec3(.48,.45,.20),vec3(.93,.79,.43),rnd),light,
            .66*smoothstep(.025,.08,depth)*smoothstep(.75,1.25,length(nq)));
    }
    // Чёткий межклеточный шов, влажная кромка и радужная плёнка.
    float film=granular*1.8+depth*18.0+facing*.85;
    vec3 spectral=.64+.29*cos(vec3(0.0,2.1,4.2)+film);
    vec3 membrane=mix(vec3(.42,.77,.84),spectral,.66);
    float rim=1.0-smoothstep(.012,.085,depth);
    float grazing=.32+.68*pow(max(0.0,facing),2.0);
    result=wall_over(result,membrane,rim*(.55+.18*exposed)*grazing);
    float seam=1.0-smoothstep(.006,.026,depth);
    result=wall_over(result,mix(membrane,vec3(.91,.97,.99),.46),
        seam*(.38+.35*grazing+.12*exposed));
    float highlight=1.0-smoothstep(.009,.027,abs(depth-.038));
    result=wall_over(result,vec3(.95,.99,1.0),highlight*pow(max(0.0,facing),4.0)*(.62+.18*exposed));
    float inner=1.0-smoothstep(.012,.04,abs(depth-.083));
    result=wall_over(result,mix(membrane,vec3(.87,.75,.49),.42),inner*.22*(.4+.6*max(0.0,-facing)));
    return result*coverage;
}

void main() {
    vec2 p=var_texcoord0*2.0-1.0;
    float kind=substrate_style.x;
    float biome=substrate_style.y;
    float phase=substrate_style.z*6.2831853;
    vec2 seed=vec2(substrate_style.z*31.0,substrate_style.w*11.0);
    vec3 cool=vec3(.29,.50,.54),warm=vec3(.39,.48,.25);
    vec3 pigment=mix(cool,warm,biome);
    if (kind<.5) {
        out_fragColor=wall_cell(p,biome,phase,seed)*var_color;
        return;
    }
    // Неколлизионный грунт: лёгкий неравномерный биофильм с тонкими нитями.
    float grain=value_noise(p*6.0+seed);
    float broad=value_noise(p*2.1+seed);
    float edge=1.0-smoothstep(.55,.98,length(p+vec2(.07*sin(phase),.06*cos(phase))));
    float matrix=smoothstep(.33,.76,broad)*(.35+.65*grain);
    float film=kind<2.5?matrix*edge*.18:0.0;
    float theta=phase*.67+substrate_style.w*.62;
    vec2 axis=vec2(cos(theta),sin(theta));
    vec2 q=vec2(dot(p,axis),dot(p,vec2(-axis.y,axis.x)));
    float curve=q.y-.16*sin(q.x*4.1+phase)-.06*cos(q.x*8.0);
    float strand=(1.0-smoothstep(.009,.028,abs(curve)))*edge;
    float split=(1.0-smoothstep(.007,.020,abs(curve-.14*sin(q.x*3.0+phase))))*edge;
    float fibers=kind>1.5?(strand*.23+split*.10):strand*.045;
    float a=clamp(film+fibers,0.0,.38);
    vec3 c=mix(pigment*.42,pigment*.94,clamp(fibers*2.4+grain*.32,0.0,1.0));
    out_fragColor=vec4(c*a,a)*var_color;
}
