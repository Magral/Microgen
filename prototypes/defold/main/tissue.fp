#version 140

in highp vec2 var_texcoord0;
in mediump vec4 var_color;
in highp vec2 var_screen_uv;
uniform lowp sampler2D gel_background_sampler;

out vec4 out_fragColor;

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
    mediump vec4 gel_shape_12;
    mediump vec4 gel_shape_34;
    mediump vec4 gel_shape_56;
    mediump vec4 gel_shape_78;
    mediump vec4 gel_shape_rest;
    mediump vec4 tissue_optics; // x: refraction, y: dissolve, z: lumen glow, w: fragment seam.
};

#include "/main/tissue_deform.glsl"
#include "/main/gel_contour.glsl"
#include "/visual_core/materials/noise.glsl"


// Все слои используют premultiplied alpha, как GUI Defold.
// Альфа цитоплазмы пропускает реальное окружение, а не имитирует его тёмной краской.
vec4 gel_over(vec4 base, vec3 color, float alpha)
{
    alpha=clamp(alpha,0.0,1.0);
    return vec4(clamp(color,0.0,1.0)*alpha,alpha)+base*(1.0-alpha);
}

// Локальная сферическая оптика: полупрозрачная толща, объёмный
// отражённый свет и яркий узкий блик вместо нарисованного кольца.
vec4 gel_organelle(vec4 base, vec2 q, vec3 color, vec2 light, float mask, float strength)
{
    float rr=dot(q,q);
    if (rr>=1.04) return base;
    float d=sqrt(rr);
    float fill=1.0-smoothstep(.86,1.02,d);
    float dome=sqrt(max(0.0,1.0-rr));
    vec3 n=normalize(vec3(q,max(.035,dome)));
    vec3 l=normalize(vec3(light*.78,.72));
    vec3 h=normalize(l+vec3(0.0,0.0,1.0));
    float diffuse=max(0.0,dot(n,l));
    float spec=pow(max(0.0,dot(n,h)),52.0);
    float fresnel=pow(1.0-dome,3.0);
    float shadow=1.0-smoothstep(.18,.92,length(q+light*.28));
    base=gel_over(base,color*(.34+.48*diffuse),fill*mask*strength*(.26+.31*dome));
    base=gel_over(base,color*.30,shadow*fill*mask*strength*.22);
    base=gel_over(base,mix(color,vec3(.76,.88,.92),.54),fresnel*fill*mask*strength*.42);
    return gel_over(base,vec3(.96,.99,.96),spec*fill*mask*strength*.61);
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
    float radius2=dot(source,source);
    float radial=sqrt(radius2);
    vec2 normal=radial>.0001?source/radial:vec2(1.0,0.0);
    vec2 contour=gel_contour(normal,gel_shape_12,gel_shape_34,gel_shape_56,gel_shape_78,gel_shape_rest.x);
    float edge_slope=contour.y/max(.45,contour.x);
    vec2 surface_normal=normalize(normal-vec2(-normal.y,normal.x)*edge_slope);
    float distance=(contour.x-radial)*inversesqrt(1.0+edge_slope*edge_slope);
    // Якобиан локальных координат нужен для смещения в экранном UV;
    // вычисляем до ветвления по силуэту, чтобы производные были определены.
    bool refracting=tissue_size.z<.5 && tissue_optics.x>.5;
    highp vec2 px=vec2(0.0),py=vec2(0.0),sx=vec2(0.0),sy=vec2(0.0);
    // Ветвление однородно для всего узла GUI, производные определены.
    if (refracting) {
        px=dFdx(p); py=dFdy(p);
        sx=dFdx(var_screen_uv); sy=dFdy(var_screen_uv);
    }
    float feather=clamp(fwidth(distance)*.65,.003,.075);
    float coverage=1.0-smoothstep(-feather,feather,-distance);
    if (coverage<=0.0) {out_fragColor=vec4(0.0);return;}
    mediump vec4 rgba=vec4(0.0);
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
        if (tissue_optics.w>0.0) {
            float seam=min(mod(cut_angle-first,turn),mod(last-cut_angle,turn));
            coverage*=mix(1.0,smoothstep(0.0,.045,seam),tissue_optics.w*.85);
        }
    }

    // Адаптация порогового dissolve Visual-Core к реальному силуэту.
    // Монотонный игровой прогресс вместо циклического времени; не рисуем
    // прямоугольную подложку или огненную кромку. Премультипликация
    // сохраняется при умножении финального RGBA на coverage.
    if (tissue_optics.y>0.0) {
        float noise=value_noise(source*vec2(8.0,8.0)+vec2(gel_shape_12.x*11.0,2.1));
        noise=mix(noise,value_noise(source*16.0+11.3),.34);
        float threshold=mix(-.12,1.12,tissue_optics.y);
        coverage*=smoothstep(threshold-.025,threshold+.025,noise);
        if (coverage<=0.0) {out_fragColor=vec4(0.0);return;}
    }

    // Высота желе падает от центра к свободному краю, а в узких
    // псевдоподиях мениск занимает большую долю поперечного сечения.
    // Нормаль трёхмерная, с направленным широким и зеркальным бликом.
    float mask=1.0;
    float membrane=smoothstep(.15,.80,radial/max(.45,contour.x));
    vec2 light_dir=tissue_light.xy;
    bool compact=tissue_size.z>.5;
    float depth=max(0.0,distance);
    float t=clamp(radial/max(.42,contour.x),0.0,1.0);
    float dome=sqrt(max(.0,1.0-t*t));
    // Ширина мениска изменяется вдоль контуров; выпуклые концы
    // псевдоподий получают мягкую световую линзу, впадины — тонкую.
    // На концах отростков более толстый выпуклый мениск.
    float tip=clamp((contour.x-.69)*2.1,0.0,1.0);
    float roll=exp(-depth*(4.6+1.9*clamp(abs(edge_slope),0.0,1.4)-1.0*tip));
    float coarse=.5;
    if (!compact) coarse=value_noise(source*7.0+vec2(gel_shape_12.x*11.0,2.1));
    float fine=compact?.5:value_noise(source*19.0+vec2(4.7,coarse*2.0));
    vec2 tangent=vec2(-surface_normal.y,surface_normal.x);
    // Переход от тонкой внутренней цитоплазмы к выпуклому краю.
    vec2 slope=surface_normal*(.16*t+(1.95+.38*tip)*roll)+tangent*(coarse-.5)*.36;
    // Микрорельеф нарушает идеально гладкую повторяющуюся полосу.
    if (!compact) slope+=tangent*(fine-.5)*.17*roll;
    slope*=smoothstep(.0,.18,radial);
    vec3 n=normalize(vec3(slope,1.0));
    vec3 l=normalize(vec3(light_dir*.88,.58));
    vec3 h=normalize(l+vec3(0.0,0.0,1.0));
    float diffuse=max(0.0,dot(n,l));
    float spec=pow(max(0.0,dot(n,h)),44.0);
    float broad=pow(max(0.0,dot(n,h)),9.0);
    vec3 opposite=normalize(vec3(-light_dir*.65,.75));
    float secondary=pow(max(0.0,dot(n,normalize(opposite+vec3(0.0,0.0,1.0)))),20.0);
    float fresnel=0.025+0.975*pow(1.0-clamp(n.z,0.0,1.0),2.5);
    float facing=dot(surface_normal,light_dir);
    vec3 water=mix(vec3(.20,.53,.60),vec3(.34,.52,.36),tissue_light.w*.20);
    // Цвет наследственности остаётся различимым, не превращая гель
    // в окрашенную непрозрачную пластмассу.
    vec3 family=mix(water,tissue_pigment.rgb,.23+.23*tissue_pigment.w);
    float nuclei=clamp(gel_shape_rest.z,1.0,3.0);
    float tissue_type=clamp(gel_shape_rest.w,0.0,2.0);
    float gel_alpha=(compact?.30:.085)+.065*dome+.072*coarse;
    vec3 gel=family*(.83+.47*diffuse+.14*fine);
    rgba=gel_over(rgba,gel,gel_alpha);
    // Влажный изгибающийся объём вместо равномерной двойной обводки.
    float body_rim=1.0-smoothstep(.015,.115,depth);
    float irregular=.56+.44*coarse;
    // Интерференционный оттенок тонкой плёнки: фаза зависит от
    // угла нормали и толщины, а не от единого цвета всего организма.
    float film=2.2*n.z+1.7*coarse+depth*4.2;
    vec3 spectral=.60+.27*cos(vec3(0.0,2.1,4.2)+film*3.1);
    spectral=mix(vec3(.50,.80,.88),spectral,.72);
    rgba=gel_over(rgba,vec3(.045,.13,.17),roll*(1.0-diffuse)*.085);
    // Ядро, слегка смещённое и с мягким рельефом. У всех форм оно
    // остаётся различимым через полупрозрачную цитоплазму.
    vec2 drift=tissue_flow.xy*.4+vec2(.045,-.035);
    vec2 main_shift=nuclei>1.5?vec2(-.12,.025):vec2(0.0);
    vec2 main_size=nuclei>1.5?vec2(.255,.219):vec2(.335,.275);
    vec2 nq=(source-drift-main_shift)/main_size;
    if (!compact && dot(nq,nq)<1.32) {
        // Мелкая деформация ядра создаёт органическую, а не идеальную сферу.
        float warp=value_noise(nq*3.1+vec2(2.4,6.7))-.5;
        nq+=vec2(warp,-warp*.64)*.16;
    }
    float nucleus=1.0-smoothstep(.83,1.0,length(nq));
    vec3 nucleus_color=mix(vec3(.49,.29,.64),family,.10);
    // Хроматин является цветом объёмной органеллы, а не перекрытым
    // нижним слоем. Нерегулярная сеть видна под собственным бликом.
    if (!compact && nucleus>0.0) {
        float chromatin=value_noise(nq*4.2+vec2(4.0,8.0));
        float strands=value_noise(nq*13.0+vec2(chromatin*2.0,5.1));
        float network=1.0-smoothstep(.035,.17,abs(strands-.51));
        nucleus_color=mix(vec3(.30,.15,.47),vec3(.83,.57,.92),chromatin);
        nucleus_color=mix(nucleus_color,vec3(.85,.70,.94),network*.33);
    }
    rgba=gel_organelle(rgba,nq,nucleus_color,light_dir,mask,.94);
    // Собственная оболочка ядра: прозрачная фиолетовая сфера с
    // направленным отражением. Не рисуем сплошной белый круг.
    if (!compact && nucleus>0.0) {
        float nr=length(nq);
        vec2 nn=nq/max(nr,.001);
        float nuclear_rim=1.0-smoothstep(.03,.13,abs(nr-.83));
        float nuclear_light=.24+.76*max(0.0,dot(nn,light_dir));
        rgba=gel_over(rgba,vec3(.72,.57,.87),nuclear_rim*nucleus*nuclear_light*.38);
    }
    if (!compact) {
        // Неодинаковые крупные вакуоли с прозрачным содержимым.
        // Те же два прохода органелл: дополнительные ядра заменяют
        // часть вакуолей, а не увеличивают число вычислений.
        vec2 left_center=nuclei>2.5?vec2(.08,.27):vec2(-.34,.28);
        vec2 right_center=nuclei>1.5?vec2(.24,-.15):vec2(.36,-.23);
        vec2 left_size=nuclei>2.5?vec2(.205,.177):vec2(.15+.035*tissue_type,.14+.022*tissue_type);
        vec2 right_size=nuclei>1.5?vec2(.228,.19):vec2(.21-.024*tissue_type,.18-.018*tissue_type);
        vec3 left_color=nuclei>2.5?nucleus_color:mix(vec3(.65,.75,.30),family,.22*tissue_type);
        vec3 right_color=nuclei>1.5?nucleus_color:mix(vec3(.35,.68,.76),family,.26*tissue_type);
        rgba=gel_organelle(rgba,(source-left_center-drift*.5)/left_size,left_color,light_dir,mask,.77);
        rgba=gel_organelle(rgba,(source-right_center+drift*.3)/right_size,right_color,light_dir,mask,.74);
        // Непериодическая россыпь золотистых частиц: один ближайший
        // смещённый центр в каждой ячейке, без дополнительных текстур.
        vec2 uv=(source+drift*.28)*(12.0+3.0*tissue_type)+vec2(gel_shape_34.y*17.0,1.7);
        vec2 cell=floor(uv);
        float seed=lattice(cell);
        vec2 offset=vec2(lattice(cell+vec2(19.0,3.0)),lattice(cell+vec2(5.0,29.0)));
        // Небольшие вкрапления с редкими крупными сферическими гранулами.
        float grain_radius=mix(.09,.48,seed*seed*seed);
        vec2 gq=(fract(uv)-mix(vec2(.28),vec2(.72),offset))/grain_radius;
        float inner=(1.0-body_rim*.9)*(1.0-nucleus*.93)*smoothstep(.01,.08,depth);
        // Плавающие сферические включения разных размеров и оттенков.
        // Один ближайший центр на ячейку, без перебора соседей.
        if (seed>.18 && dot(gq,gq)<1.04) {
            vec3 gold=mix(mix(vec3(.49,.50,.23),vec3(.96,.82,.43),seed),family,.16+.15*tissue_type);
            rgba=gel_organelle(rgba,gq,gold,light_dir,inner,.58+.35*seed);
        }
        // Тонкие облака цитоплазмы внутри желе не создают клетчатой сетки.
        float cloud=smoothstep(.63,.91,coarse)*smoothstep(.37,.78,fine);
        rgba=gel_over(rgba,vec3(.65,.82,.74),cloud*inner*.14);
        // Широкий слабый блик придаёт толщину слою без сплошной заливки.
        float sheen=(1.0-smoothstep(.03,.46,length(source-light_dir*.48)))*(1.0-nucleus);
        rgba=gel_over(rgba,vec3(.65,.89,.92),sheen*mask*.07*tissue_light.z);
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
        rgba.rgb=mix(rgba.rgb,rgba.rgb*.55,chamber*inner*.36);
        rgba.rgb=min(rgba.rgb+organ_tint*opacity*(lumen*.22*pulse+chamber_edge*.065+duct*.048),vec3(rgba.a));
    }
    // Внешняя оптика рисуется ПОСЛЕ внутренних органелл: один
    // непрерывный влажный слой поверх ядра, вакуолей и включений.
    float light_energy=clamp(tissue_light.z*1.48,.70,1.35);
    float meniscus=1.0-smoothstep(.008,.055,depth);
    float reflected=broad*roll*(.45+.40*fine);
    rgba=gel_over(rgba,spectral,fresnel*.79*irregular+body_rim*.035);
    rgba=gel_over(rgba,vec3(.61,.85,.94),reflected*.16*light_energy);
    // Узкий влажный блик ярче на вершинах, а широкая линза остаётся прозрачной.
    rgba=gel_over(rgba,vec3(.95,.99,1.0),spec*(.12+.88*roll)*(.60+.40*tip)*irregular*light_energy);
    rgba=gel_over(rgba,vec3(.86,.76,.48),secondary*roll*.34*light_energy);
    // Тонкая светлая кромка лишь на освещённых участках. Противоположный
    // край остаётся прозрачным, без повторяющейся тёмной обводки.
    float grazing=pow(max(0.0,facing),2.0);
    float edge_sheen=(1.0-smoothstep(.005,.026,abs(depth-.016)));
    rgba=gel_over(rgba,mix(spectral,vec3(.94,.99,.96),.48),
        meniscus*(.06+.35*grazing)*irregular*light_energy);
    rgba=gel_over(rgba,mix(spectral,vec3(1.0,.96,.78),.35),
        edge_sheen*(.16+.48*grazing)*irregular*light_energy);
    // Тонкая радужная полоса внутри оболочки, неодинаковая по длине.
    // Слабое отражение холодной среды и тёплой каустики на противоположном
    // склоне. Цветовая полоса не имеет одинаковой ширины по всему периметру.
    float film_depth=.045+.025*tip+.019*coarse;
    float inner_film=1.0-smoothstep(.009,.047,abs(depth-film_depth));
    rgba=gel_over(rgba,spectral,inner_film*(.06+.23*grazing)*irregular);
    float caustic=(1.0-smoothstep(.009,.039,abs(depth-(.078+.027*tip))))*pow(max(0.0,-facing),3.0);
    rgba=gel_over(rgba,mix(vec3(.63,.84,.83),vec3(.96,.81,.50),fine),caustic*.26*light_energy);
    mediump float wound = clamp(cut * (0.50 + 0.13 * tissue_wounds.z) * membrane, 0.0, 0.48);
    rgba.rgb = mix(rgba.rgb, vec3(0.56, 0.23, 0.34) * rgba.a, wound);
    rgba.rgb = min(rgba.rgb * (1.0 + bite * (0.23 + 0.12 * tissue_contact.w)), vec3(rgba.a));
    // Реальное преломление захваченного фона: закон Снеллиуса для
    // направления луча, ограничение амплитуды по размеру клетки.
    // Мелкие NPC и портреты в меню не читают буфер вообще.
    if (refracting) {
        highp float det=px.x*py.y-px.y*py.x;
        if (abs(det)>1e-10) {
            vec3 ray=refract(vec3(0.0,0.0,-1.0),n,1.0/1.34);
            highp vec2 shift=ray.xy/max(.35,-ray.z)*(.30+.20*dome);
            highp vec2 delta=(sx*(shift.x*py.y-shift.y*py.x)
                             +sy*(px.x*shift.y-px.y*shift.x))/det;
            delta=clamp(delta,vec2(-.026),vec2(.026));
            if (tissue_optics.x>1.5) delta=vec2(0.0); // контрольная сцена: та же оптика, без сдвига
            // На самой границе и в плотных органах вклад исчезает.
            float transmission=smoothstep(.008,.045,depth)*(.40+.42*roll);
            float a=transmission*(1.0-rgba.a);
            // У почти непрозрачных участков вклад меньше одного шага
            // 8-битного цвета. Не читаем текстуру для таких пикселей.
            if (a>.004) {
                vec3 through=texture(gel_background_sampler,clamp(var_screen_uv+delta,vec2(0.001),vec2(.999))).rgb;
                rgba+=vec4(through*a,a);
            }
        }
    }
    if (tissue_optics.z>0.0) {
        float lumen=1.0-smoothstep(.15,.55,length(source-vec2(.18,.12)));
        rgba.rgb=min(rgba.rgb+vec3(.34,.84,.59)*rgba.a*lumen*tissue_optics.z,vec3(rgba.a));
    }
    out_fragColor = vec4(min(rgba.rgb,vec3(rgba.a)),rgba.a) * var_color * coverage;
}
