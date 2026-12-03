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
void wall_edge(vec2 q,vec4 plane,inout float distance,inout vec2 normal,inout float exposed,
               inout vec2 outer,inout vec2 outer_normal,inout vec2 next_normal,
               inout float contact_distance,inout float second,inout vec2 second_normal) {
    float d=plane.z-dot(q,plane.xy);
    if (d<distance) {
        second=distance;second_normal=normal;
        distance=d;normal=plane.xy;exposed=plane.w;
    } else if (d<second) {second=d;second_normal=plane.xy;}
    // Внешний край можно округлять; межклеточный шов остаётся точным.
    if (plane.w>.5) {
        if (d<outer.x) {outer.y=outer.x;next_normal=outer_normal;outer.x=d;outer_normal=plane.xy;}
        else if (d<outer.y) {outer.y=d;next_normal=plane.xy;}
    } else contact_distance=min(contact_distance,d);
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
    float aa=clamp((abs(dFdx(p.x))+abs(dFdy(p.y)))*.64,.004,.045);
    if (max(abs(p.x),abs(p.y))>.94) return vec4(0.0);
    // Волны в общей системе координат: обе стороны шва деформируются одинаково.
    highp vec2 world=wall_center.zw+p*(104.0/110.0);
    vec2 warp=vec2(sin(world.y*3.1+sin(world.x*1.7)),
                   sin(world.x*2.9+cos(world.y*1.9)))*.052;
    vec2 q=p-wall_center.xy+warp;
    float d=10.0,exposed=0.0,contact_distance=10.0,second=10.0;
    vec2 normal=vec2(0,1),outer=vec2(10.0),outer_normal=vec2(0,1),next_normal=vec2(0,1);
    vec2 second_normal=vec2(0,1);
    wall_edge(q,wall_plane_1,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_2,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_3,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_4,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_5,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_6,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_7,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    wall_edge(q,wall_plane_8,d,normal,exposed,outer,outer_normal,next_normal,contact_distance,second,second_normal);
    // Выпуклые наружные сегменты вместо прямых сторон отдельных капсул.
    // Модификация исчезает в окрестности общей биссектрисы (contact_distance<=.035).
    // Поэтому контакт клеток и непрерывность межклеточной ткани сохраняются.
    float free_edge=smoothstep(.035,.18,contact_distance);
    if (outer.x<1.0 && free_edge>0.0) {
        vec2 tangent=vec2(-outer_normal.y,outer_normal.x);
        float along=dot(q,tangent);
        float bulge=.048-.105*min(along*along,1.0);
        float blend=clamp(1.0-(outer.y-outer.x)/.22,0.0,1.0);
        float curved=outer.x+(bulge-.057*blend*blend)*free_edge;
        d=min(contact_distance,curved);
        if (curved<contact_distance) {
            exposed=1.0;
            normal=normalize(mix(outer_normal,next_normal,blend*.5*free_edge)
                +tangent*(.21*along*free_edge)+vec2(.0001));
        }
    }
    float coverage=1.0-smoothstep(-aa,aa,-d-.009);
    if (coverage<=0.0) return vec4(0.0);
    float depth=max(0.0,d);
    vec2 light=normalize(vec2(-.56,.83));
    // Сглаживание оптической нормали в углах, НЕ смещение линии шва.
    // Толщина и освещение меняются непрерывно между соседними гранями.
    float corner=1.0-smoothstep(.005,.15,max(0.0,second-d));
    vec2 curved_normal=normalize(mix(normal,second_normal,corner*.44)+vec2(.0001));
    float facing=dot(curved_normal,light);
    float granular=value_noise(q*8.0+seed);
    float dome=smoothstep(.0,.42,depth);
    // Гелевая толща прозрачнее в центре.
    vec3 water=mix(vec3(.19,.50,.59),vec3(.32,.49,.33),biome);
    // Прозрачная сердцевина и тонкий холодный слой на глубине.
    float tissue_depth=smoothstep(.015,.17,depth);
    vec4 result=wall_over(vec4(0.0),water*(.70+.40*dome+.15*granular),
        .115+.095*dome+.035*granular);
    result=wall_over(result,vec3(.20,.35,.47),
        (1.0-tissue_depth)*.08*(1.0-max(0.0,facing)));
    // Собственное ядро с неоднородным хроматином.
    vec2 drift=vec2(sin(phase*1.3+seed.x),cos(phase*.9+seed.x))*.085;
    vec2 nq=(q-drift)/vec2(.218+.028*granular,.185+.028*granular);
    if (dot(nq,nq)<1.08) {
        float detail=value_noise(nq*5.2+seed);
        float strands=value_noise(nq*13.0+detail*2.0);
        vec3 violet=mix(vec3(.30,.16,.49),vec3(.78,.50,.88),detail);
        violet=mix(violet,vec3(.83,.69,.92),(1.0-smoothstep(.035,.18,abs(strands-.51)))*.30);
        result=wall_organelle(result,nq,violet,light,.98);
        float nr=length(nq);
        float rim_n=1.0-smoothstep(.035,.16,abs(nr-.83));
        float nlight=.26+.74*max(0.0,dot(nq/max(nr,.001),light));
        result=wall_over(result,vec3(.77,.57,.91),rim_n*nlight*.29);
    }
    result=wall_organelle(result,(q-vec2(.24,-.18))/vec2(.132,.109),
        mix(vec3(.32,.68,.70),vec3(.49,.65,.30),biome),light,.74);
    result=wall_organelle(result,(q-vec2(-.24,.19))/vec2(.106,.133),vec3(.66,.69,.31),light,.66);
    // Не тратим вычисления на гранулы под ядром и в самой мембране.
    if (depth>.035 && dot(nq,nq)>.75) {
        vec2 uv=q*13.0+seed;
        vec2 id=floor(uv);
        float rnd=lattice(id);
        vec2 offset=vec2(rnd,fract(rnd*17.73+.37));
        vec2 g=(fract(uv)-mix(vec2(.24),vec2(.76),offset))/mix(.075,.44,rnd*rnd*rnd);
        if (rnd>.25 && dot(g,g)<1.08) {
            result=wall_organelle(result,g,mix(vec3(.48,.45,.20),vec3(.95,.81,.45),rnd),light,
                .76*smoothstep(.035,.10,depth)*smoothstep(.85,1.35,length(nq)));
        }
    }
    // Общая влажная оболочка: широкая стекловидная линза на внешних
    // сегментах и более тонкие внутренние перегородки.
    float width=mix(.095,.157,exposed);
    float roll=exp(-depth*mix(10.0,6.6,exposed));
    vec3 n=normalize(vec3(curved_normal*roll*(1.7+.65*exposed),1.0));
    vec3 h=normalize(vec3(light*.78,1.72));
    float spec=pow(max(0.0,dot(n,h)),34.0);
    float fresnel=.035+.965*pow(1.0-n.z,2.1);
    // Внешняя радужная полоса согласована в координатах мира, а не
    // начинается заново с каждой клетки. Внутренние швы тоньше.
    float film=depth*24.0+facing*.9+mix(granular*1.9,
        1.15*sin(world.x*.67+world.y*.83),exposed);
    vec3 spectral=.61+.34*cos(vec3(0.0,2.1,4.2)+film);
    vec3 membrane=mix(vec3(.37,.80,.88),spectral,.78);
    float rim=1.0-smoothstep(.012,width,depth);
    float grazing=.23+.77*pow(max(0.0,facing),2.0);
    result=wall_over(result,membrane,fresnel*.76+rim*(.23+.22*exposed)*grazing);
    float seam=1.0-smoothstep(.004,.023,depth);
    result=wall_over(result,mix(membrane,vec3(.91,.97,.99),.35),
        seam*(.27+.25*grazing+.24*exposed));
    float highlight=1.0-smoothstep(.008,.035,abs(depth-mix(.034,.047,exposed)));
    result=wall_over(result,vec3(.95,.99,1.0),max(highlight*grazing*(.60+.21*exposed),spec*roll*.78));
    float inner=1.0-smoothstep(.012,.049,abs(depth-(.065+.032*exposed+.015*granular)));
    result=wall_over(result,mix(spectral,vec3(.87,.75,.49),.28),inner*(.25+.12*exposed)*(.35+.65*max(0.0,-facing)));
    // Малые светлые узлы в местах встречи мембран, без крупных шариков.
    float junction=corner*(1.0-smoothstep(.025,.075,depth))*(1.0-exposed*.45);
    result=wall_over(result,mix(membrane,vec3(.95,.84,.99),.64),junction*.26);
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
