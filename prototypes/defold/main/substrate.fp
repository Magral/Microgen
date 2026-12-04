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
    // Два расстояния задают округлую внутреннюю поверхность клетки.
    // Мягкий минимум относится только к оптике: покрытие и точный
    // межклеточный шов остаются на исходной геометрии.
    float corner=clamp(1.0-max(0.0,second-d)/.22,0.0,1.0);
    // Более плавная внутренняя линза, не меняющая геометрию шва.
    float optical_depth=max(0.0,depth-.078*corner*corner);
    vec2 curved_normal=normalize(mix(normal,second_normal,corner*.5)+vec2(.0001));
    float facing=dot(curved_normal,light);
    float granular=value_noise(q*8.0+seed);
    float radial=length(q);
    float dome=sqrt(max(0.0,1.0-min(1.0,radial*radial*2.35)));
    // Гелевая толща прозрачнее в центре.
    vec3 water=mix(vec3(.19,.50,.59),vec3(.32,.49,.33),biome);
    // Общий прозрачный межклеточный матрикс заполняет пространство
    // между округлыми внутренними объёмами. Цвет и толщина не зависят
    // от идентификатора клетки вблизи общего шва.
    float matrix_contact=(1.0-smoothstep(.012,.135,contact_distance));
    float bulk=smoothstep(.01,.19,optical_depth);
    vec4 result=wall_over(vec4(0.0),mix(water,vec3(.46,.69,.74),.23),
        .075+.22*matrix_contact);
    vec3 body_light=mix(water*.65,water*1.30,dome);
    result=wall_over(result,body_light,(.09+.055*granular)*bulk);
    // Рассеянный свет в толще, с мягким переходом от ядра к краю.
    float transmitted=dome*(.45+.55*granular);
    result=wall_over(result,mix(water,vec3(.51,.76,.75),.36),
        transmitted*.125*bulk);
    // Собственное ядро с неоднородным хроматином.
    vec2 drift=vec2(sin(phase*1.3+seed.x),cos(phase*.9+seed.x))*.085;
    // Независимая ориентация ядра; округлая неровность оболочки.
    vec2 nucleus_pos=q-drift;
    float turn=.65*sin(seed.x+phase);
    float ct=cos(turn), st=sin(turn);
    vec2 nq=vec2(ct*nucleus_pos.x-st*nucleus_pos.y,
        st*nucleus_pos.x+ct*nucleus_pos.y)
        /vec2(.23+.024*granular,.18+.025*granular);
    if (dot(nq,nq)<1.08) {
        float detail=value_noise(nq*4.4+seed);
        float strands=value_noise(nq*15.0+detail*2.0);
        vec3 violet=mix(vec3(.30,.16,.49),vec3(.78,.50,.88),detail);
        violet=mix(violet,vec3(.86,.70,.94),(1.0-smoothstep(.025,.15,abs(strands-.51)))*.37);
        result=wall_organelle(result,nq,violet,light,.98);
        float nr=length(nq);
        float rim_n=1.0-smoothstep(.035,.16,abs(nr-.83));
        float nlight=.26+.74*max(0.0,dot(nq/max(nr,.001),light));
        result=wall_over(result,vec3(.77,.57,.91),rim_n*nlight*.34);
        // Небольшое ядрышко, смещённое внутри объёмного ядра.
        vec2 nucleolus=nq-vec2(.22,-.16);
        float nd=length(nucleolus);
        result=wall_over(result,vec3(.57,.31,.72),(1.0-smoothstep(.13,.25,nd))*.30);
        result=wall_over(result,vec3(.90,.73,.96),(1.0-smoothstep(.025,.10,length(nucleolus-light*.075)))*.28);
    }
    // Вакуоли разных размеров и направлений, без одинаковой раскладки
    // в каждом тайле. Сдвиг мал, чтобы не пересекать общую мембрану.
    vec2 vac_a=vec2(.22,-.19)+vec2(st,ct)*.045;
    vec2 vac_b=vec2(-.24,.18)+vec2(ct,-st)*.04;
    result=wall_organelle(result,(q-vac_a)/vec2(.108+.030*abs(st),.105+.022*abs(ct)),
        mix(vec3(.32,.68,.70),vec3(.49,.65,.30),biome),light,.78);
    result=wall_organelle(result,(q-vac_b)/vec2(.095+.030*abs(ct),.110+.025*abs(st)),vec3(.66,.69,.31),light,.71);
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
    // Трёхмерная линза с широким скатом и узким влажным отражением.
    // Внешний объём толще, внутренние перегородки не превращаются
    // в две одинаковые яркие контурные линии.
    float width=mix(.145,.245,exposed);
    float roll=exp(-optical_depth*mix(7.1,5.0,exposed));
    vec2 radial_normal=q/max(radial,.001);
    vec3 n=normalize(vec3(curved_normal*roll*(1.34+.42*exposed)
        +radial_normal*(.34*(1.0-dome)),1.0));
    vec3 h=normalize(vec3(light*.78,1.72));
    float nh=max(0.0,dot(n,h));
    // Общие степени для широкого и узкого блика без двух pow.
    float nh2=nh*nh, nh4=nh2*nh2, nh8=nh4*nh4;
    float nh16=nh8*nh8;
    float spec=nh16*nh16*nh4*nh2;
    float broad=nh4*nh2*nh;
    float fresnel=.025+.975*pow(1.0-clamp(n.z,0.0,1.0),2.15);
    // Единая фаза отражения вдоль общей ткани; спектральный цвет
    // меняется от толщины и угла поверхности, не от номера клетки.
    float film=optical_depth*24.0+1.45*n.z
        +1.45*sin(world.x*.67+world.y*.83);
    vec3 spectral=.63+.30*cos(vec3(0.0,2.1,4.2)+film);
    vec3 membrane=mix(vec3(.43,.80,.88),spectral,.67);
    float rim=1.0-smoothstep(.012,width,optical_depth);
    float lit=max(0.0,facing);
    float grazing=.18+.82*lit*lit;
    // Холодный рассеянный отблеск и преломлённый свет в толще
    // мембраны (аналитическая имитация, без чтения фонового кадра).
    result=wall_over(result,membrane,fresnel*.68+rim*(.14+.24*exposed)*grazing);
    result=wall_over(result,vec3(.69,.86,.93),broad*roll*(.10+.11*exposed));
    // Межклеточная перегородка состоит из общей влажной плёнки и
    // тонкой контактной линии, а не из двух отдельных цветных рамок.
    float seam=1.0-smoothstep(.004,.023,depth);
    vec3 contact_tint=mix(vec3(.57,.79,.87),spectral,.36);
    result=wall_over(result,contact_tint,matrix_contact*rim*(.13+.14*grazing)*(1.0-exposed));
    result=wall_over(result,mix(vec3(.75,.89,.92),spectral,.28),
        seam*(.27+.18*grazing+.18*exposed));
    float highlight=1.0-smoothstep(.007,.032,abs(optical_depth-mix(.042,.063,exposed)));
    // Неравномерный зеркальный блик, вместо сплошной неоновой полосы.
    float reflection=.72+.28*sin(world.x*3.1+world.y*2.4+granular*1.2);
    result=wall_over(result,vec3(.96,.99,1.0),
        max(highlight*grazing*(.43+.42*exposed),spec*roll*.83)*reflection);
    float opposite=max(0.0,-facing);
    float opposite_light=opposite*opposite*opposite;
    float inner=1.0-smoothstep(.015,.064,abs(optical_depth-(.087+.035*exposed)));
    result=wall_over(result,mix(spectral,vec3(.89,.79,.51),.32),
        inner*(.16+.14*exposed)*(.30+.70*opposite_light));
    // Внутренние углы заполнены матриксом, округлые тела сходятся
    // в небольшом полупрозрачном узле вместо провала в воду.
    float junction=corner*(1.0-smoothstep(.020,.12,depth))*matrix_contact;
    result=wall_over(result,mix(vec3(.52,.75,.80),spectral,.40),junction*.28);
    // Вторичная тёплая каустика на внутреннем склоне наружной оболочки.
    float caustic=(1.0-smoothstep(.012,.046,abs(optical_depth-.145)))*exposed;
    result=wall_over(result,mix(vec3(.87,.75,.51),spectral,.47),caustic*opposite_light*.20);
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
