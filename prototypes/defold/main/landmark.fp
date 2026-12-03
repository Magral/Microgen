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
    float radius = length(p);
    vec4 result = vec4(0.0);
    float pulse = 1.0+0.025*sin(time*1.65+phase);
    p /= pulse;
    float r = length(p);
    if (r > 1.40) { out_fragColor=result*var_color; return; }
    float theta = atan(p.y,p.x+0.00001);
    // У каждого типа своя анатомия: ДНК-узел, питательные камеры,
    // паразитический венец или многоклеточная колония.
    float lobes = parasite ? 5.0 : 6.0;
    float thorn = parasite ? pow(max(0.0,cos(theta*5.0+phase)),12.0) : 0.0;
    float shape = 0.72 + (parasite ? 0.12 : 0.07)*cos(theta*lobes+phase)
        + 0.045*sin(theta*3.0-phase) + 0.025*sin(theta*7.0+phase*1.7);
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
    vec2 anchor = vec2(cos(sector),sin(sector))*(0.43+cell_variation);
    vec2 capsule_size = kind < 1.5 ? vec2(0.17,0.15) : vec2(0.20,0.18);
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
    if (kind < 0.5) {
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
