-- Смысловые мини-иллюстрации: светящаяся микробиология, не модель хитбокса.
-- Рисуются один раз на ключ каталога; не используют RNG забега.
local M={}
local N=96
local pi=math.pi
local sqrt,cos,sin,abs=math.sqrt,math.cos,math.sin,math.abs
local function clamp(v) return math.max(0,math.min(1,v)) end
local function rgb(s) return {tonumber(s:sub(1,2),16),tonumber(s:sub(3,4),16),tonumber(s:sub(5,6),16)} end
local W=rgb("eaffff")
local palettes={
 tentacle="62efd1",acid="bcf65d",spikes="ffbd69",pulse="7dcfff",division="ed9eff",
 trail="a4f761",infection="ff82b4",cilia="9cf6dd",enzymes="ffc86b",electric="71e9ff",
 barrier="8fbaff",devour="ff9971",chemoreceptor_ridge="c4a0ff",osmotic_vacuole="bbf969",
 synaptic_node="d5a5ff",metabolism="a2f6ad",catalysis="ffd18a",armor="a4caff",
 regen="77ffb6",speed="ffdc83",magnet="d6a3ff"
}
local function canvas()
 local pixels={}
 for i=1,N*N*4 do pixels[i]=0 end
 local function put(x,y,c,a)
  if x<0 or y<0 or x>=N or y>=N or a<=0 then return end
  a=clamp(a)
  local i=(y*N+x)*4+1
  local old=pixels[i+3]
  local out=a+old*(1-a)
  for k=0,2 do pixels[i+k]=(c[k+1]*a+pixels[i+k]*old*(1-a))/out end
  pixels[i+3]=out
 end
 local function ellipse(x,y,rx,ry,c,alpha,style)
  for py=math.max(0,math.floor(y-ry-2)),math.min(N-1,math.ceil(y+ry+2)) do
   for px=math.max(0,math.floor(x-rx-2)),math.min(N-1,math.ceil(x+rx+2)) do
    local u,v=(px-x)/rx,(py-y)/ry
    local d=sqrt(u*u+v*v)
    local a=clamp((1-d)*math.min(rx,ry)+.5)
    if a>0 then
     if style=="glow" then a=a*(1-clamp(d))^2
     elseif style=="glass" then
      local light=clamp(.53-.35*u-.40*v)
      local rim=math.exp(-((d-.85)/.12)^2)
      put(px,py,c,a*alpha*(.24+.52*rim+.24*light))
      put(px,py,W,a*alpha*rim*light*.48)
      a=0
     end
     put(px,py,c,a*alpha)
    end
   end
  end
 end
 local function line(x1,y1,x2,y2,r,c,alpha)
  local dx,dy=x2-x1,y2-y1
  local len=dx*dx+dy*dy
  for y=math.max(0,math.floor(math.min(y1,y2)-r-1)),math.min(N-1,math.ceil(math.max(y1,y2)+r+1)) do
   for x=math.max(0,math.floor(math.min(x1,x2)-r-1)),math.min(N-1,math.ceil(math.max(x1,x2)+r+1)) do
    local t=len>0 and clamp(((x-x1)*dx+(y-y1)*dy)/len) or 0
    local d=sqrt((x-x1-t*dx)^2+(y-y1-t*dy)^2)
    put(x,y,c,clamp(r+.5-d)*alpha)
   end
  end
 end
 local function arc(x,y,rx,ry,a,b,c,r,alpha)
  local steps=math.max(4,math.ceil(abs(b-a)*math.max(rx,ry)/3))
  local ox,oy=x+rx*cos(a),y+ry*sin(a)
  for i=1,steps do
   local t=a+(b-a)*i/steps
   local nx,ny=x+rx*cos(t),y+ry*sin(t)
   line(ox,oy,nx,ny,r,c,alpha)
   ox,oy=nx,ny
  end
 end
 local function path(p,r,c,a)
  for i=1,#p-2,2 do line(p[i],p[i+1],p[i+2],p[i+3],r,c,a) end
 end
 local function finish()
  local out={}
  for i=1,#pixels,4 do
   out[#out+1]=string.char(math.floor(pixels[i]+.5),math.floor(pixels[i+1]+.5),
    math.floor(pixels[i+2]+.5),math.floor(pixels[i+3]*255+.5))
  end
  return table.concat(out)
 end
 return ellipse,line,arc,path,finish
end
function M.generate(key)
 local id=key:gsub("^evolution_","")
 local c=palettes[id] and rgb(palettes[id])
 if not c then return nil end
 local e,l,a,p,finish=canvas()
 local dark=rgb("102c40")
 local ink=rgb("071c2b")
 local function glow(x,y,r,col) e(x,y,r,r,col or c,.7,"glow") end
 local function dot(x,y,r,col)
  col=col or c
  glow(x,y,r*3,col);e(x,y,r,r,col,.96);e(x-r*.25,y-r*.30,r*.43,r*.43,W,.84)
 end
 local function beam(points,r,col)
  col=col or c
  p(points,r+2,col,.19);p(points,r,col,.86);p(points,math.max(.55,r*.33),W,.72)
 end
 local function arrow(x,y,tx,ty,col)
  col=col or c
  local dx,dy=tx-x,ty-y
  local d=sqrt(dx*dx+dy*dy)
  if d==0 then return end
  dx,dy=dx/d,dy/d
  l(x,y,tx,ty,1.1,col,.9)
  l(tx,ty,tx-6*dx+3*dy,ty-6*dy-3*dx,1.1,col,.9)
  l(tx,ty,tx-6*dx-3*dy,ty-6*dy+3*dx,1.1,col,.9)
 end
 local function cell(x,y,r,col)
  col=col or c
  glow(x,y,r*1.6,col)
  e(x,y,r,r*.90,ink,.98)
  e(x,y,r,r*.90,col,.87,"glass")
  e(x-3,y+1,r*.48,r*.42,col,.48,"glass")
  dot(x-3,y+1,math.max(1.7,r*.17),col)
  a(x,y,r*.89,r*.79,3.4,5.3,W,.65,.76)
  for k=1,5 do
   local t=k*2.39
   e(x+cos(t)*r*.64,y+sin(t)*r*.54,1.25,1.05,col,.75)
  end
 end
 local function helix(x,y,height)
  local left,right={},{}
  for i=0,16 do
   local yy=y+height*i/16
   local dx=10*cos(i*pi/4)
   left[#left+1]=x+dx;left[#left+1]=yy
   right[#right+1]=x-dx;right[#right+1]=yy
   if i%2==0 then l(x+dx,yy,x-dx,yy,.85,W,.65) end
  end
  beam(left,1.6,c);beam(right,1.6,rgb("79d6ff"))
 end
 -- Общее тёмное поле микроскопа, но главный образ и композиция индивидуальны.
 e(48,48,44,43,dark,.88,"glow");glow(48,48,43,c)
 a(48,48,42,42,0,2*pi,c,.55,.24)
 for i=1,12 do
  local t=i*2.399
  local r=35+(i%3)*3
  e(48+cos(t)*r,48+sin(t)*r,.7+(i%2)*.4,.8,c,.48)
 end
 if id=="osmotic_vacuole" then
  -- Стеклянный резервуар с четырьмя зарядами и входящим потоком.
  e(49,48,28,30,ink,.96);e(49,48,28,30,c,1,"glass")
  a(49,48,23,25,.1,3.5,c,1.2,.65)
  for _,q in ipairs({{39,39},{57,39},{39,57},{57,57}}) do dot(q[1],q[2],4,c) end
  arrow(10,32,25,40);arrow(12,65,25,57);a(49,48,31,33,3.6,5.5,W,1.1,.9)
 elseif id=="metabolism" then
  helix(48,19,58)
  for i=1,4 do
   local y=28+i*10
   dot(16+i%2*4,y,2.1);arrow(23,y,34,y)
   dot(79-i%2*4,y,1.9);arrow(73,y,62,y)
  end
 elseif id=="barrier" then
  cell(41,49,15,c)
  a(41,49,29,31,-1.7,1.7,c,4,.28)
  a(41,49,29,31,-1.7,1.7,c,1.8,.96)
  a(41,49,34,36,-1.25,1.25,W,.8,.66)
  a(41,49,23,25,-1.35,1.35,c,.8,.55)
  beam({86,23,69,39,80,40,87,52},1.7,rgb("ffb977"))
  dot(69,39,3,W);arrow(70,55,86,68,rgb("ffb977"))
 elseif id=="tentacle" then
  cell(30,56,17)
  beam({37,48,45,33,57,23,71,26,78,40},3.1)
  beam({39,58,56,57,67,48,78,51,81,61},2.4)
  beam({31,69,48,78,62,74,68,65},2)
  cell(78,48,9,rgb("ff9c8b"))
 elseif id=="acid" then
  cell(45,48,20)
  for i=1,7 do
   local t=i*2*pi/7
   local x,y=45+cos(t)*29,48+sin(t)*29
   dot(x,y,2.7);a(x,y,6,6,.1,4,c,.8,.48)
  end
  a(45,48,27,27,0,2*pi,c,1.3,.77)
  cell(77,61,8,rgb("ff9b80"))
 elseif id=="spikes" then
  cell(26,64,16)
  for i=1,5 do
   local t=-1.43+(i-1)*.34
   local x,y=27+cos(t)*20,61+sin(t)*20
   local tx,ty=27+cos(t)*57,61+sin(t)*57
   beam({x,y,tx,ty},1.5);arrow(x,y,tx,ty)
  end
 elseif id=="pulse" then
  cell(48,48,12)
  for i=1,3 do a(48,48,13+i*8,13+i*8,0,2*pi,c,1.8-i*.3,.9-i*.14) end
  for i=1,4 do local t=i*pi/2+.5;arrow(48+cos(t)*29,48+sin(t)*29,48+cos(t)*42,48+sin(t)*42) end
 elseif id=="division" then
  cell(43,46,16)
  a(48,48,31,28,0,2*pi,c,.7,.5)
  for _,q in ipairs({{19,30},{75,36},{56,77}}) do cell(q[1],q[2],10) end
  arrow(50,27,63,29);arrow(32,69,45,76)
 elseif id=="trail" then
  cell(72,29,14)
  for i=1,8 do local x,y=69-i*7,33+i*6;glow(x,y,12);dot(x,y,2+i%3) end
  a(26,65,18,12,0,2*pi,c,1,.65)
  a(42,53,13,9,0,2*pi,c,.9,.52)
 elseif id=="infection" then
  cell(63,48,23,rgb("9caec8"))
  for i=1,8 do local t=i*2.39;dot(63+cos(t)*13,48+sin(t)*13,2.6,c) end
  for i=1,5 do local y=24+i*9;dot(16+i%2*5,y,2);arrow(25,y,39,40+i*3) end
 elseif id=="cilia" then
  cell(34,58,19)
  for i=1,9 do local t=-1.5+i*.23
   local x,y=34+cos(t)*17,58+sin(t)*17
   beam({x,y,x+cos(t)*13,y+sin(t)*13,x+cos(t+.28)*28,y+sin(t+.28)*28},1.25)
  end
  a(34,58,41,38,-1.4,.72,W,1.15,.85)
 elseif id=="enzymes" then
  cell(26,52,15)
  for i=1,5 do dot(39+i*5,48+sin(i)*10,2.8) end
  cell(72,43,17,rgb("a2b9cb"))
  a(72,43,21,21,0,2*pi,c,1.1,.9);dot(72,43,5)
 elseif id=="electric" then
  cell(20,65,10);cell(51,25,11);cell(77,65,12)
  beam({24,57,36,47,30,40,48,32,42,49,59,48,55,58,73,62},1.7)
  beam({49,35,59,40,54,49},1.2)
 elseif id=="devour" then
  e(37,49,25,27,ink,1);e(37,49,25,27,c,.98,"glass")
  a(39,48,25,25,.85,5.43,c,3,.94)
  for i=1,4 do local t=-1.2+i*.18;beam({39+cos(t)*25,48+sin(t)*25,39+cos(t)*14,48+sin(t)*14},1.9) end
  for i=1,4 do local t=.4+i*.18;beam({39+cos(t)*25,48+sin(t)*25,39+cos(t)*14,48+sin(t)*14},1.9) end
  cell(73,49,12,rgb("ffce93"));arrow(85,71,61,59)
 elseif id=="chemoreceptor_ridge" then
  cell(24,56,15)
  for i=1,3 do local y=33+i*11;beam({32,52,43,y,49,y},1.7);dot(49,y,2) end
  cell(72,42,12,rgb("ffae9f"))
  a(72,42,19,19,0,2*pi,c,1.25,.95)
  for i=1,4 do local t=i*pi/2;l(72+cos(t)*15,42+sin(t)*15,72+cos(t)*24,42+sin(t)*24,1.4,W,.9) end
 elseif id=="synaptic_node" then
  for i=1,5 do local t=i*2*pi/5-pi/2;local x,y=48+cos(t)*30,48+sin(t)*30;beam({48,48,(x+48)/2+4,(y+48)/2-3,x,y},1.25);cell(x,y,8) end
  cell(48,48,13);dot(48,48,4,W)
 elseif id=="catalysis" then
  local q={{26,31},{50,19},{72,34},{66,65},{41,77},{23,57}}
  for i=1,#q do local v,w=q[i],q[i%#q+1];beam({v[1],v[2],w[1],w[2]},1.7);dot(v[1],v[2],5) end
  beam({48,30,40,49,53,48,46,66},2.8,W)
 elseif id=="armor" then
  cell(48,48,19)
  for i=1,8 do local t=i*pi/4;local x,y=48+cos(t)*26,48+sin(t)*26
   e(x,y,8,7,c,.94,"glass");a(48,48,29,29,t-.30,t+.30,W,2,.8) end
  a(48,48,34,34,0,2*pi,c,.9,.8)
 elseif id=="regen" then
  cell(38,52,22)
  beam({48,31,43,40,51,45,43,54,49,62,44,71},1.4,W)
  for i=1,4 do dot(67+i%2*6,28+i*11,2.1);arrow(66,28+i*11,54,35+i*6) end
  beam({72,20,72,37},2.2);beam({64,28,80,28},2.2)
 elseif id=="speed" then
  cell(62,34,16)
  for i=1,4 do local y=30+i*10;beam({9,y+20,26,y+11,42,y+13,54,y},1.35) end
  arrow(55,16,82,16);arrow(59,73,86,54)
 elseif id=="magnet" then
  cell(48,48,15)
  for i=1,3 do a(48,48,18+i*6,18+i*6,0,2*pi,c,.65,.55) end
  for i=1,6 do local t=i*pi/3;local x,y=48+cos(t)*36,48+sin(t)*36;dot(x,y,2.5);arrow(x-cos(t)*5,y-sin(t)*5,48+cos(t)*19,48+sin(t)*19) end
 end
 if key~=id then
  -- Высшая эволюция: отдельная золотая корона, не повтор базовой карточки.
  local gold=rgb("ffe0a0")
  a(48,48,44,44,0,2*pi,gold,1.0,.9)
  for i=1,6 do local t=i*pi/3;dot(48+cos(t)*43,48+sin(t)*43,1.8,gold) end
 end
 return finish(),N,N
end
return M
