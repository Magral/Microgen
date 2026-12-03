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

// Колонии: разные пространственные структуры, без симметричного венца
// и искусственного внешнего кольца. Все координаты визуальные.
vec2 colony_center(int i,int variant) {
    if (variant==0) {
        // Изогнутая цепочка дочерних клеток.
        if (i==0) return vec2(-.52,-.13);
        if (i==1) return vec2(-.32,.08);
        if (i==2) return vec2(-.07,.15);
        if (i==3) return vec2(.15,-.02);
        if (i==4) return vec2(.40,-.12);
        return vec2(.56,.13);
    }
    if (variant==1) {
        // Ветвящаяся колония, две неравномерные дочерние ветви.
        if (i==0) return vec2(-.44,-.25);
        if (i==1) return vec2(-.19,-.13);
        if (i==2) return vec2(.06,.03);
        if (i==3) return vec2(.28,.28);
        if (i==4) return vec2(.43,.48);
        if (i==5) return vec2(.33,-.12);
        return vec2(.54,-.27);
    }
    if (variant==2) {
        // Плотное асимметричное скопление, без общего центрального ядра.
        if (i==0) return vec2(-.41,.03);
        if (i==1) return vec2(-.17,.29);
        if (i==2) return vec2(.12,.27);
        if (i==3) return vec2(-.12,-.06);
        if (i==4) return vec2(.21,-.05);
        if (i==5) return vec2(-.03,-.33);
        return vec2(.43,.12);
    }
    // Незамкнутый серп с открытым участком водной среды.
    if (i==0) return vec2(-.42,.37);
    if (i==1) return vec2(-.43,.08);
    if (i==2) return vec2(-.30,-.20);
    if (i==3) return vec2(-.04,-.36);
    if (i==4) return vec2(.27,-.28);
    return vec2(.48,-.10);
}
vec2 colony_rotate(vec2 p,float a) {
    float c=cos(a),s=sin(a);
    return vec2(c*p.x-s*p.y,s*p.x+c*p.y);
}
vec4 colony_cell(vec4 base,vec2 q,vec3 tint,vec3 core,vec2 light,float identity,float aa) {
    float r=length(q);
    float body=1.0-smoothstep(1.0-aa,1.0+aa,r);
    if (body<=0.0) return base;
    float dome=sqrt(max(0.0,1.0-min(1.0,r*r)));
    vec3 n=normalize(vec3(q,max(.045,dome)));
    vec3 l=normalize(vec3(light*.83,.77));
    float diff=max(0.0,dot(n,l));
    float shine=pow(max(0.0,dot(n,normalize(l+vec3(0,0,1)))),30.0);
    float edge=pow(1.0-dome,2.1);
    // Вода просвечивает через цитоплазму, ядро не связано с общим центром.
    base=over(base,tint*(.62+.53*diff),body*(.105+.065*dome));
    vec2 shift=vec2(sin(identity*3.1),cos(identity*2.7))*.20;
    vec2 nq=(q-shift)/vec2(.34,.30);
    float nr=length(nq);
    float nucleus=1.0-smoothstep(.84,1.04,nr);
    if (nucleus>0.0) {
        float chromatin=value_noise(nq*4.8+identity);
        vec3 violet=mix(vec3(.33,.19,.53),mix(core,vec3(.69,.43,.85),.68),chromatin);
        float nd=sqrt(max(0.0,1.0-min(1.0,nr*nr)));
        base=over(base,violet,nucleus*body*(.40+.25*nd));
        float highlight=1.0-smoothstep(.035,.27,length(nq-light*.35));
        base=over(base,vec3(.94,.88,1.0),highlight*nucleus*body*.48);
    }
    // Один прозрачный резервуар и мелкие неоднородные включения.
    vec2 vq=(q-vec2(.42,-.22))/vec2(.19,.16);
    float vr=length(vq);
    float vac=1.0-smoothstep(.85,1.03,vr);
    base=over(base,core,vac*body*.23);
    base=over(base,vec3(.90,.98,.91),band(vr,.83,.035,.15)*vac*body*.30);
    vec2 grain=q*5.5+vec2(identity,identity*.53);
    vec2 cell=floor(grain);
    float seed=lattice(cell);
    vec2 offset=vec2(seed,lattice(cell+vec2(17,29)));
    float dist=length(fract(grain)-mix(vec2(.28),vec2(.72),offset));
    float speck=(1.0-smoothstep(.085,.18,dist))*step(.39,seed)*(1.0-nucleus);
    base=over(base,mix(core,vec3(.98,.79,.38),.62),speck*body*.46);
    vec3 film=mix(core,vec3(.71,.91,.98),.50);
    base=over(base,film,edge*body*.37);
    base=over(base,vec3(.96,.99,1.0),shine*body*.65);
    return base;
}
vec4 draw_colony(vec2 p,int variant,float time,float phase,vec3 tint,vec3 core) {
    float angle=phase*.57+.11*sin(phase*2.1);
    vec2 pos=colony_rotate(p,-angle);
    vec2 light=colony_rotate(normalize(vec2(-.56,.83)),-angle);
    float aa=clamp(fwidth(p.x)+fwidth(p.y),.004,.055);
    // Быстрое отсечение за пределами общей оболочки.
    if (length(pos)>1.03) return vec4(0.0);
    int count=(variant==1||variant==2)?7:6;
    float matrix=10.0;
    vec2 gradient=vec2(0,1);
    vec4 cells=vec4(0.0);
    for (int i=0;i<7;i++) {
        if (i>=count) break;
        float id=float(i)+phase*1.73+float(variant)*7.0;
        vec2 center=colony_center(i,variant);
        center+=vec2(sin(id*2.7),cos(id*3.4))*.025;
        center+=vec2(sin(time*.82+id),cos(time*.65+id*1.7))*.012;
        float size=.195+.034*sin(id*2.3)+.020*cos(id*3.1);
        vec2 axes=vec2(size*(1.10+.15*sin(id)),size*(.92+.10*cos(id*1.7)));
        float turn=.65*sin(id*1.6)+.25*sin(time*.50+id);
        vec2 local=colony_rotate(pos-center,-turn);
        vec2 q=local/axes;
        float r=length(q);
        // Плавное объединение отдельных оболочек, без глобального круга.
        float d=(r-1.0)*min(axes.x,axes.y)-.078;
        vec2 n=colony_rotate(normalize(q/axes+vec2(.0001)),turn);
        float blend=clamp(.5+.5*(matrix-d)/.145,0.0,1.0);
        matrix=mix(matrix,d,blend)-.145*blend*(1.0-blend);
        gradient=mix(gradient,n,blend);
        if (r<1.10) cells=colony_cell(cells,q,tint,core,colony_rotate(light,-turn),id,clamp(aa/size,.015,.15));
    }
    float coverage=1.0-smoothstep(-aa,aa,matrix);
    if (coverage<=0.0) return vec4(0.0);
    float depth=max(0.0,-matrix);
    float detail=value_noise(pos*12.0+phase);
    vec2 normal=normalize(gradient+vec2(.0001));
    float facing=dot(normal,light);
    float rim=1.0-smoothstep(.006,.085,depth);
    float glint=pow(max(0.0,facing),4.0);
    float film=detail*2.0+depth*18.0+facing*.7;
    vec3 spectral=.65+.26*cos(vec3(0.0,2.1,4.2)+film);
    vec4 result=over(vec4(0.0),mix(tint,vec3(.37,.65,.71),.35),.075+.05*detail);
    result=cells+result*(1.0-cells.a);
    result=over(result,mix(core,spectral,.65),rim*(.12+.32*glint));
    float wet=1.0-smoothstep(.006,.027,abs(depth-.016));
    result=over(result,vec3(.94,.99,.96),wet*glint*(.55+.35*detail));
    float reflected=band(depth,.054,.010,.030)*pow(max(0.0,-facing),3.0);
    result=over(result,mix(spectral,core,.3),reflected*.28);
    return result*coverage;
}

// Живое гнездо: прозрачная слизистая капсула, а не пиктограмма.
vec4 nest_vesicle(vec4 base,vec2 q,vec3 pigment,vec2 light,float strength) {
    float rr=dot(q,q);
    if (rr>1.10) return base;
    float r=sqrt(rr), dome=sqrt(max(0.0,1.0-rr));
    float fill=1.0-smoothstep(.86,1.04,r);
    vec3 n=normalize(vec3(q,max(.045,dome)));
    vec3 l=normalize(vec3(light*.83,.77));
    float diff=max(0.0,dot(n,l));
    float spec=pow(max(0.0,dot(n,normalize(l+vec3(0,0,1)))),30.0);
    float fresnel=pow(1.0-dome,2.4);
    base=over(base,pigment*(.39+.65*diff),fill*strength*(.18+.25*dome));
    base=over(base,mix(pigment,vec3(.76,.92,.95),.52),fresnel*fill*strength*.46);
    return over(base,vec3(.96,.99,1.0),spec*fill*strength*.68);
}
vec4 draw_nest(vec2 p,float kind,float used,float time,float phase,vec3 tint,vec3 core) {
    float turn=.65*sin(phase*1.7);
    vec2 pos=colony_rotate(p,-turn);
    vec2 light=colony_rotate(normalize(vec2(-.56,.83)),-turn);
    float activity=1.0-used*.84;
    pos/=1.0+.022*activity*sin(time*1.2+phase);
    vec2 axes=kind<.5?vec2(.78,.60):kind<1.5?vec2(.72,.74):vec2(.73,.65);
    vec2 q=pos/axes;
    float radial=length(q);
    float angle=atan(q.y,q.x+.00001);
    float shape=1.0+.095*cos(angle*2.0+phase)+.055*sin(angle*3.0-phase)
        +.040*cos(angle*5.0+phase*.7);
    if (kind>1.5) shape+=.095*cos(angle*4.0+phase*.65);
    // Пустая оболочка сжимается, но не закрывает фон тёмным пятном.
    shape*=1.0-used*.16;
    float depth=(shape-radial)*min(axes.x,axes.y);
    float aa=clamp(fwidth(depth)*.75,.004,.055);
    float coverage=1.0-smoothstep(-aa,aa,-depth);
    if (coverage<=0.0) return vec4(0.0);
    float d=max(0.0,depth);
    float grain=value_noise(q*8.0+phase);
    float dome=sqrt(max(0.0,1.0-pow(clamp(radial/shape,0.0,1.0),2.0)));
    float facing=dot(normalize(q+vec2(.0001)),light);
    vec4 result=over(vec4(0.0),mix(tint,vec3(.27,.53,.58),.38),
        (.080+.075*dome+.06*grain)*(1.0-used*.32));
    // Неравномерные пузырьки и питательные включения в объёме.
    // Ближайшая ячейка вместо цикла по всем гранулам.
    vec2 uv=q*(kind<1.5?5.0:6.0)+vec2(phase,phase*.63);
    vec2 cell=floor(uv);
    float seed=lattice(cell);
    vec2 off=vec2(seed,lattice(cell+vec2(13.0,31.0)));
    vec2 local_grain=(fract(uv)-mix(vec2(.26),vec2(.74),off))/mix(.14,.43,seed*seed);
    float embedded=smoothstep(.025,.12,d);
    if (seed>.24 && dot(local_grain,local_grain)<1.10) {
        vec3 pigment=mix(tint,core,seed);
        if (kind>.5 && kind<1.5) pigment=mix(pigment,vec3(.91,.74,.30),.68);
        result=nest_vesicle(result,local_grain,pigment,light,embedded*activity*.76);
    }
    if (kind<.5) {
        // Хроматин в вытянутом полупрозрачном ядре: спираль только внутри.
        vec2 nq=colony_rotate(q+vec2(.06,-.035),.33)/vec2(.37,.48);
        float nr=length(nq);
        result=nest_vesicle(result,nq,vec3(.52,.30,.73),light,.89*activity);
        float inside=(1.0-smoothstep(.74,.97,nr))*activity;
        if (inside>0.0) {
            float thread=.23*sin(nq.y*8.2+phase+.22*sin(time*.45));
            float a=line_mask(nq.x-thread,.017,.024);
            float b=line_mask(nq.x+thread,.017,.024);
            float rung=line_mask(sin(nq.y*25.0+phase),.12,.14)
                *(1.0-smoothstep(abs(thread),abs(thread)+.07,abs(nq.x)));
            result=over(result,vec3(.75,.57,.92),rung*inside*.33);
            result=over(result,vec3(.86,.76,.98),max(a,b)*inside*.54);
        }
    } else if (kind<1.5) {
        // Три неодинаковые пищевые вакуоли, а не равномерный венец.
        result=nest_vesicle(result,(q-vec2(-.25,.18))/vec2(.32,.27),vec3(.72,.77,.31),light,.82*activity);
        result=nest_vesicle(result,(q-vec2(.28,-.20))/vec2(.27,.32),vec3(.42,.73,.32),light,.75*activity);
        result=nest_vesicle(result,(q-vec2(.32,.37))/vec2(.18,.16),vec3(.94,.73,.25),light,.72*activity);
    } else {
        // Паразит: тёмные секреторные резервуары и тонкие живые нити.
        result=nest_vesicle(result,(q-vec2(-.25,.10))/vec2(.30,.39),vec3(.63,.24,.31),light,.88*activity);
        result=nest_vesicle(result,(q-vec2(.29,-.13))/vec2(.24,.34),vec3(.80,.34,.21),light,.80*activity);
        float vessel=line_mask(q.y-.17*sin(q.x*4.7+phase),.016,.031)
            *smoothstep(-.80,-.48,q.x)*(1.0-smoothstep(.48,.81,q.x));
        result=over(result,vec3(.86,.35,.28),vessel*embedded*activity*(.30+.15*sin(time*2.2+phase)));
    }
    // Истощённая капсула имеет только тонкие складки и остаточный матрикс.
    float fold=band(d,.053+.015*grain,.012,.022);
    result=over(result,vec3(.43,.48,.52),fold*used*.11);
    float rim=1.0-smoothstep(.008,.095,d);
    float grazing=pow(max(0.0,facing),3.0);
    vec3 spectral=.64+.25*cos(vec3(0.0,2.1,4.2)+grain*3.1+d*14.0);
    spectral=mix(mix(core,vec3(.66,.83,.88),.65),spectral,.58*(1.0-used*.75));
    result=over(result,spectral,rim*(.10+.27*grazing)*(1.0-used*.36));
    float wet=band(d,.018,.006,.020);
    result=over(result,vec3(.94,.98,1.0),wet*grazing*(.45+.32*grain)*(1.0-used*.58));
    float inner=band(d,.061,.010,.030)*pow(max(0.0,-facing),3.0);
    result=over(result,mix(spectral,core,.32),inner*.23*(1.0-used*.58));
    return result*coverage;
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
    if (colony) {
        out_fragColor=draw_colony(p,int(clamp(kind-3.0,0.0,3.0)),time,phase,tint,core)*var_color;
        return;
    }
    out_fragColor=draw_nest(p,kind,used,time,phase,tint,core)*var_color;
}
