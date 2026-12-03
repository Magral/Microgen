#version 140
in highp vec2 var_texcoord0;
in mediump vec4 var_color;
out vec4 out_fragColor;
uniform fs_uniforms {
    // x: тип (стенка, грунт, грунт с волокном, волокно);
    // y: биом; z,w: постоянная фаза и вариант.
    mediump vec4 substrate_style;
};
#include "/visual_core/materials/noise.glsl"

void main() {
    vec2 p=var_texcoord0*2.0-1.0;
    float kind=substrate_style.x;
    float biome=substrate_style.y;
    float phase=substrate_style.z*6.2831853;
    vec2 seed=vec2(substrate_style.z*31.0,substrate_style.w*11.0);
    vec3 cool=vec3(.29,.50,.54),warm=vec3(.39,.48,.25);
    vec3 pigment=mix(cool,warm,biome);
    if (kind<.5) {
        // Плотная слизистая перегородка. Центральный квадрат соответствует
        // физической клетке 110×110 в узле 208×208, края мягко перекрываются.
        vec2 q=abs(p);
        float box=length(max(q-vec2(.34),vec2(0.0)))+min(max(q.x-.34,q.y-.34),0.0);
        float grain=value_noise(p*8.0+seed);
        float d=.355-box+(grain-.5)*.045;
        float aa=clamp(fwidth(d),.004,.045);
        float a=1.0-smoothstep(-aa,aa,-d);
        if (a<=0.0) {out_fragColor=vec4(0.0);return;}
        float depth=max(0.0,d);
        float broad=value_noise(p*3.1+seed);
        float matrix=value_noise(p*19.0+seed*.67);
        // Волокна и пористость ткани, без рисованных точек и чёрных полос.
        float fold=1.0-smoothstep(.03,.16,abs(matrix-.49));
        float thickness=smoothstep(.0,.28,depth);
        float light=clamp(.65-.24*p.x+.27*p.y+.24*broad,.25,1.0);
        vec3 color=mix(pigment*.22,pigment*.82,light);
        color=mix(color,pigment*.53,fold*.21);
        vec2 uv=p*8.0+seed;
        vec2 cell=floor(uv);
        float h=lattice(cell);
        vec2 offset=vec2(h,lattice(cell+vec2(7.0,13.0)));
        float pore=length((fract(uv)-mix(vec2(.25),vec2(.75),offset))/mix(.13,.33,h*h));
        float opening=(1.0-smoothstep(.57,1.0,pore))*step(.55,h)*thickness;
        color=mix(color,pigment*.18,opening*.48);
        float rim=1.0-smoothstep(.007,.082,depth);
        float facing=clamp(.47-.41*p.x+.43*p.y,0.0,1.0);
        color=mix(color,mix(pigment,vec3(.73,.86,.81),.55),rim*facing*.60);
        float sheen=(1.0-smoothstep(.008,.028,abs(depth-.016)))*facing*facing;
        color=mix(color,vec3(.77,.89,.86),sheen*.36);
        // Преграда более плотная, чем живые клетки; мягкие края видны,
        // но не маскируют столкновение под свободную воду.
        a*=.83+.14*thickness;
        out_fragColor=vec4(color*a,a)*var_color;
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
