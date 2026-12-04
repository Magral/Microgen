-- Прозрачные микроводоросли. Однократная растеризация четырёх вариантов;
-- размещение, параллакс, движение и загрузка текстур остаются в Visual-Core.
local M={}
local function clamp(v) return math.max(0,math.min(1,v)) end
local function mix(a,b,t) return a+(b-a)*t end
local function hash(x,y,seed)
    local n=(x*374761+y*668265+seed*127412)%65521
    return ((n*n+8191*n+131)%65521)/65520
end
function M.rasterize(kind,seed,w,h,toxic)
    local pixels={}
    for i=1,w*h*4 do pixels[i]=0 end
    local pigment=toxic and {139,164,76} or {70,165,161}
    local tip=kind=="coral" and (toxic and {190,143,98} or {155,134,178}) or pigment
    local white={216,238,226}
    local function put(x,y,c,a)
        if x<0 or y<0 or x>=w or y>=h or a<=0 then return end
        a=clamp(a)
        local k=(y*w+x)*4+1
        local old=pixels[k+3]
        local total=a+old*(1-a)
        for j=0,2 do pixels[k+j]=(c[j+1]*a+pixels[k+j]*old*(1-a))/total end
        pixels[k+3]=total
    end
    local function line(x1,y1,x2,y2,r,c,opacity)
        local dx,dy=x2-x1,y2-y1
        local ll=dx*dx+dy*dy
        for y=math.max(0,math.floor(math.min(y1,y2)-r-2)),math.min(h-1,math.ceil(math.max(y1,y2)+r+2)) do
            for x=math.max(0,math.floor(math.min(x1,x2)-r-2)),math.min(w-1,math.ceil(math.max(x1,x2)+r+2)) do
                local t=ll>0 and clamp(((x-x1)*dx+(y-y1)*dy)/ll) or 0
                local u,v=x-x1-t*dx,y-y1-t*dy
                local d=math.sqrt(u*u+v*v)
                local a=clamp(r+.6-d)
                if a>0 then
                    local light=clamp(.55-.24*u/math.max(r,.5)-.27*v/math.max(r,.5))
                    put(x,y,c,a*opacity*(.45+.50*light))
                    put(x,y,white,a*opacity*light*.14)
                end
            end
        end
    end
    local function vesicle(cx,cy,rx,ry,angle,c)
        local ca,sa=math.cos(angle),math.sin(angle)
        local r=math.max(rx,ry)+2
        for y=math.max(0,math.floor(cy-r)),math.min(h-1,math.ceil(cy+r)) do
            for x=math.max(0,math.floor(cx-r)),math.min(w-1,math.ceil(cx+r)) do
                local dx,dy=x-cx,y-cy
                local u,v=(dx*ca+dy*sa)/rx,(-dx*sa+dy*ca)/ry
                local rr=u*u+v*v
                local d=math.sqrt(rr)
                local a=clamp((1-d)*math.min(rx,ry)+.5)
                if a>0 then
                    local dome=math.sqrt(math.max(0,1-rr))
                    local light=clamp(.55-.28*u-.35*v)
                    local rim=math.exp(-((d-.84)/.13)^2)
                    local glint=math.exp(-((u+.32)^2+(v+.32)^2)*18)
                    put(x,y,c,a*(.19+.23*dome+.26*rim))
                    put(x,y,white,a*(rim*light*.23+glint*.35))
                    if rr<.55 and hash(x,y,seed)>.94 then put(x,y,c,.25) end
                end
            end
        end
    end
    local scale=math.min(w,h)/96
    local function tube(x,y,ex,ey,r,c)
        line(x*scale,y*scale,ex*scale,ey*scale,r*scale,c,.65)
    end
    local function bubble(x,y,rx,ry,a,c)
        vesicle(x*scale,y*scale,rx*scale,ry*scale,a,c)
    end
    if kind=="kelp" then
        local px,py=47,84
        for i=1,10 do
            local t=i/10
            local x=47+math.sin(t*4.3+seed*.1)*8*t
            local y=84-70*t
            tube(px,py,x,y,2.4-1.3*t,pigment)
            if i>=2 and i<=9 then
                local side=i%2==0 and 1 or -1
                local ex=x+side*(9+8*hash(i,7,seed))
                local ey=y-5-4*hash(i,3,seed)
                tube(x,y,ex,ey,1.1,pigment)
                bubble(ex,ey,8+4*hash(i,5,seed),2.7+1.5*hash(i,9,seed),-side*.65,pigment)
            end
            px,py=x,y
        end
        bubble(px,py,4.0,5.5,.4,tip)
    else
        local function branch(x,y,angle,len,depth,id)
            local a=angle+(hash(id,depth,seed)-.5)*.40
            local ex,ey=x+math.cos(a)*len,y+math.sin(a)*len
            tube(x,y,ex,ey,.7+depth*.55,pigment)
            if depth>1 then
                branch(ex,ey,a-.58,len*.69,depth-1,id*2+1)
                branch(ex,ey,a+.49,len*.74,depth-1,id*2+2)
            else bubble(ex,ey,3.8,5.5,a+math.pi*.5,tip) end
        end
        branch(47,83,-math.pi*.5,24,4,1)
        branch(47,83,-math.pi*.5-.55,19,3,19)
        branch(47,83,-math.pi*.5+.52,17,3,29)
    end
    local out={}
    for i=1,#pixels,4 do
        out[#out+1]=string.char(math.floor(pixels[i]+.5),math.floor(pixels[i+1]+.5),
            math.floor(pixels[i+2]+.5),math.floor(pixels[i+3]*255+.5))
    end
    return table.concat(out),w,h
end
return M
