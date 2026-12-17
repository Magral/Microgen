// Воспроизводимые процедурные текстуры раскрытия и трофея, без внешних изображений.
// Запуск: node prototypes/defold/tools/bake_cyst_reveal.mjs
import {writeFileSync} from "node:fs";
import {fileURLToPath} from "node:url";
function clamp(x){return Math.max(0,Math.min(1,x))}
function smooth(a,b,x){const t=clamp((x-a)/(b-a));return t*t*(3-2*t)}
function membranePixels(kind,w,h){const data=[];for(let j=0;j<h;j++){data.push(0);for(let i=0;i<w;i++){let x=2*(i+.5)/w-1;const y=2*(j+.5)/h-1;if(kind.endsWith("_left"))x=(x-1)*.5;else if(kind.endsWith("_right"))x=(x+1)*.5;
const a=Math.atan2(y*1.14,x),r=Math.hypot(x,y*1.14),contour=.81+.055*Math.sin(a*3+.4)+.036*Math.cos(a*5-.7)+.018*Math.sin(a*9),q=r/contour;let alpha,light;
if(kind==="cyst_bloom"){const r=Math.hypot(x,y);alpha=Math.exp(-r*r*5.6)*(1-smooth(.70,1,r));light=.86+.14*Math.exp(-r*r*8);}
else {const fill=1-smooth(.96,1.025,q),rim=Math.exp(-((q-.945)**2)*390),inner=Math.exp(-((q-.78)**2)*180),grain=.5+.5*Math.sin(74*x+4*Math.sin(y*17))*Math.sin(79*y+3*Math.sin(x*27)),cloud=.5+.5*Math.sin(8*x+5*y+1.5*Math.sin(y*9))*Math.cos(9*y-4*x);
const coreR=Math.hypot(x-.05,(y+.04)*1.12),core=1-smooth(.22,.31,coreR),coreRing=Math.exp(-((coreR-.31)**2)*420),sheen=Math.exp(-((x+.26)**2+(y+.30)**2)*11);
const vesicles=Math.max(Math.exp(-((x+.38)**2+(y-.10)**2)*240),Math.exp(-((x-.41)**2+(y+.17)**2)*180),Math.exp(-((x-.22)**2+(y-.39)**2)*300));
alpha=fill*(.26+.18*cloud+.53*rim+.20*inner+.36*core+.28*coreRing+.17*vesicles);
light=clamp(.24+.20*cloud+.50*rim+.21*inner+.29*core+.44*coreRing+.28*sheen+.23*vesicles+.08*grain);
if(kind.endsWith("_left")||kind.endsWith("_right")){const side=kind.endsWith("_left")?-1:1,cut=.025*Math.sin(y*17)+.025*Math.cos(y*7),d=side*(x-cut);alpha*=smooth(-.005,.027,d);light=clamp(light+.5*Math.exp(-((d-.034)**2)*1900));}}
const v=Math.round(clamp(light)*255);data.push(v,v,v,Math.round(clamp(alpha)*255));}}return data}
function pixels(kind,w,h){if(kind.startsWith('cyst_membrane')||kind==='cyst_bloom')return membranePixels(kind,w,h);const data=[];for(let j=0;j<h;j++){data.push(0);for(let i=0;i<w;i++){const x=2*(i+.5)/w-1,y=2*(j+.5)/h-1,r=Math.hypot(x,y),a=Math.atan2(y,x);let alpha=0,light=0;
if(kind==="cyst_petal"){
    const u=clamp((x+.96)/1.92);
    const width=.88*Math.sin(Math.PI*u)**.82;
    const v=Math.abs(y-.065*Math.sin(2*Math.PI*u))/(width+.001);
    const rim=Math.exp(-((v-.93)**2)*180);
    const veins=Math.exp(-v*v*360)+.68*Math.exp(-((v-.56)**2)*270);
    alpha=(1-smooth(.97,1.05,v))*(.2+.75*rim+.58*veins)*smooth(0,.035,width);
    light=clamp(.65+.35*rim+.32*veins);
}
else if(kind==="cyst_shard_a"||kind==="cyst_shard_b"){const q=kind.endsWith("a")?1:-1;const edge=.16*q*Math.sin(3*x)+.28*q*x*x-.10*q;const width=(.23+.045*Math.sin(x*11+q))*Math.sqrt(Math.max(0,1-(x/.91)**2));const v=Math.abs(y-edge)/(width+.0001);const shape=(1-smooth(.83,1.08,v))*(1-smooth(.83,.94,Math.abs(x)));const rim=Math.exp(-((v-.78)**2)*44);const vein=.5+.5*Math.sin(30*x+13*y+3*Math.sin(x*12));alpha=shape*(.30+.68*rim);light=.42+.45*rim+.12*vein;}
else if(kind==="cyst_pearl"){const contour=.66+.045*Math.sin(a*3+.4)+.025*Math.cos(a*7);const rr=r/contour;const fill=1-smooth(.92,1.03,rr);const glow=.45*Math.exp(-r*r*5)*(1-smooth(.80,1,r));const ring=Math.exp(-((rr-.86)**2)*75);const grain=.5+.5*Math.sin(24*x+3*Math.sin(21*y))*Math.cos(29*y);const shine=Math.exp(-((x+.22)**2+(y+.28)**2)*16);alpha=clamp(fill*(.68+.26*ring)+glow);light=clamp(.39+.32*(1-clamp(rr))+.36*ring+.27*shine+.07*grain);}
else if(kind==="cyst_plume"){const t=(x+1)*.5;const spread=.27*(.35+.65*Math.sin(Math.PI*t));const cross=Math.exp(-(((y-.10*Math.sin(x*4)) / spread)**2)*2);alpha=cross*smooth(0,.14,t)*(1-smooth(.25,1,t))*(1-smooth(.78,1,Math.abs(y)));light=.65+.35*cross;}
else if(kind==="cyst_drop"){const rr=Math.hypot(x*.85,y*1.35);const edge=1-smooth(.68,.86,rr);const halo=.2*Math.exp(-r*r*5)*(1-smooth(.8,1,r));alpha=clamp(edge*.85+halo);light=clamp(.55+.35*Math.exp(-((x+.22)**2+(y+.15)**2)*9)+.13*Math.exp(-((rr-.62)**2)*70));}
else if(kind==="architect_core"){const contour=.68+.105*Math.cos(a*3)+.025*Math.sin(a*6);const rr=r/contour;const fill=1-smooth(.94,1.02,rr);const rim=Math.exp(-((rr-.89)**2)*100);const lobes=Math.max(0,Math.cos(a*3))**4*Math.exp(-((r-.4)**2)*45);const nucleus=Math.exp(-r*r*20);const network=Math.exp(-Math.abs(Math.sin(a*3+.3*r))*11)*Math.exp(-((r-.36)**2)*18);alpha=clamp(fill*(.65+.30*rim)+.18*Math.exp(-r*r*4)*(1-smooth(.85,1,r)));light=clamp(.38+.48*rim+.30*lobes+.45*nucleus+.28*network);}
const v=Math.round(clamp(light)*255);data.push(v,v,v,Math.round(clamp(alpha)*255));}}return data}
function png(kind,w,h){function be(n){return [(n>>>24)&255,(n>>>16)&255,(n>>>8)&255,n&255]}function crc(b){let c=-1;for(const x of b){c^=x;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0)}return (c^-1)>>>0}function chunk(n,b){const k=[...n].map(c=>c.charCodeAt(0)),q=k.concat(b);return be(b.length).concat(q,be(crc(q)))}const d=pixels(kind,w,h);let z=[120,1],a=1,b=0;for(let j=0;j<d.length;j+=65535){const q=d.slice(j,j+65535),l=q.length;z=z.concat([j+l===d.length?1:0,l&255,l>>>8,(~l)&255,((~l)>>>8)&255],q);for(const v of q){a=(a+v)%65521;b=(b+a)%65521}}z=z.concat(be((b<<16)|a));return [137,80,78,71,13,10,26,10].concat(chunk("IHDR",be(w).concat(be(h),[8,6,0,0,0])),chunk("IDAT",z),chunk("IEND",[]))}
const specs=[["cyst_petal",160,128],["cyst_shard_a",80,48],["cyst_shard_b",80,48],["cyst_pearl",96,96],["cyst_plume",96,32],["cyst_drop",48,48],["architect_core",96,96],["cyst_membrane",160,160],["cyst_membrane_left",80,160],["cyst_membrane_right",80,160],["cyst_bloom",96,96]];
for(const [name,w,h] of specs)writeFileSync(fileURLToPath(new URL("../main/art/collectibles/"+name+".png",import.meta.url)),Buffer.from(png(name,w,h)));
