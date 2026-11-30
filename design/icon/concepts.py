import math, numpy as np
from PIL import Image, ImageDraw, ImageFilter
S=4; N=1024*S
def H(h,a=255): return ((h>>16)&255,(h>>8)&255,h&255,a)
def grad(top,bot,diag=True):
    y,x=np.mgrid[0:N,0:N].astype(np.float32)/N
    t=(y*0.8+x*0.2) if diag else y
    a=np.array(H(top)[:3],np.float32); b=np.array(H(bot)[:3],np.float32)
    arr=(a*(1-t[...,None])+b*t[...,None]).astype(np.uint8)
    return Image.fromarray(np.dstack([arr,np.full((N,N),255,np.uint8)]),"RGBA")
def P(*xy): return [v*S for v in xy]
def layer(): return Image.new("RGBA",(N,N),(0,0,0,0))
def line(d,a,b,w,c): 
    d.line(P(*a,*b),fill=c,width=int(w*S)); 
    for p in (a,b): d.ellipse(P(p[0]-w/2,p[1]-w/2,p[0]+w/2,p[1]+w/2),fill=c)
def dot(d,p,r,c): d.ellipse(P(p[0]-r,p[1]-r,p[0]+r,p[1]+r),fill=c)
def polar(c,ang,L): return (c[0]+L*math.cos(math.radians(ang)), c[1]-L*math.sin(math.radians(ang)))

# Each concept returns (background, foreground) so dark/tinted variants can be built like Icon Composer does.
def A(mode):
    fg=layer(); d=ImageDraw.Draw(fg); C=(512,512)
    lav=H(0xB6BDF9,150 if mode!="dark" else 120); ray=H(0xD7DBFC,235)
    for k in range(36):
        dot(d,polar(C,k*10+5,350),13,lav)
    for ang,L in ((105,190),(150,250),(195,175),(285,250),(335,190)):
        line(d,C,polar(C,ang,L),34,ray); dot(d,polar(C,ang,L),27,H(0xFFFFFF))
    for i in range(3):   # dashed red: a path being cut
        a0=60+i*55; line(d,polar(C,245,a0),polar(C,245,a0+26),26,H(0xE2574C))
    g=polar(C,42,305); line(d,C,g,54,H(0x4CDF96)); dot(d,g,48,H(0x4CDF96))
    dot(d,C,64,H(0xFFFFFF)); dot(d,C,28,H(0x1125D5))
    return grad(0x2A3EF0,0x0A1270), fg

def B(mode):
    fg=layer(); d=ImageDraw.Draw(fg); vp=(512,330)
    glow=layer(); ImageDraw.Draw(glow).ellipse(P(512-150,330-150,512+150,330+150),fill=H(0xF2BF59,110))
    fg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(40*S)))
    pts_l=[];pts_r=[]
    for i in range(41):
        t=i/40; y=1024-t*(1024-vp[1]); x=512+90*math.sin(math.pi*t*1.3)*(1-t); w=(230*(1-t)**1.1+22)/2
        pts_l.append((x-w,y)); pts_r.append((x+w,y))
    d.polygon([(a*S,b*S) for a,b in pts_l+pts_r[::-1]],fill=H(0xFFFFFF,240))
    def can(x,y,w,h): d.rounded_rectangle(P(x-w/2,y-h,x+w/2,y),radius=w*0.12*S,fill=H(0xE2574C))
    def cone(x,y,b): d.polygon(P(x-b/2,y,x,y-b,x+b/2,y),fill=H(0x3DBE7E))
    can(215,900,150,215); can(375,560,80,112)
    cone(815,880,200); cone(655,545,104)
    d.regular_polygon((512*S,330*S,44*S),4,rotation=45,fill=H(0xF2BF59))
    return grad(0x2B3BD9,0x070B3A,diag=False), fg

def C_(mode):
    fg=layer(); d=ImageDraw.Draw(fg)
    pts=[]
    for i in range(80):
        t=i/79; y=870-t*680; x=470+95*math.sin(t*math.pi*1.6-0.4)
        pts.append((x,y))
    for k in range(len(pts)-1): line(d,pts[k],pts[k+1],84,H(0xFFFFFF))
    d.rounded_rectangle(P(205,330,345,530),radius=18*S,fill=H(0xE2574C))
    d.polygon(P(680,760,760,600,840,760),fill=H(0x3DBE7E))
    dot(d,pts[-1],22,H(0xF2BF59))
    return grad(0x2A3EF0,0x0A1270), fg

def D(mode):
    fg=layer(); d=ImageDraw.Draw(fg)
    line(d,(430,830),(430,200),92,H(0xFFFFFF))
    d.rounded_rectangle(P(470,170,790,350),radius=16*S,fill=H(0xE2574C))   # signal flag
    d.polygon(P(470,420,760,500,470,580),fill=H(0x3DBE7E))                 # pennant
    return grad(0x2A3EF0,0x0A1270), fg

def render(fn,mode):
    bg,fg=fn(mode)
    if mode=="dark":
        bg=grad(0x22243A,0x0E0F1A)
    if mode=="tinted":
        bg=grad(0x1C1C1E,0x0B0B0C)
        a=np.array(fg).astype(np.float32); lum=(a[...,0]*.3+a[...,1]*.59+a[...,2]*.11)
        tint=np.array([200,215,255],np.float32)
        rgb=(lum[...,None]/255*tint).clip(0,255)
        fg=Image.fromarray(np.dstack([rgb,a[...,3]]).astype(np.uint8),"RGBA")
    bg.alpha_composite(fg); return bg.resize((1024,1024),Image.LANCZOS)

def squircle(sz):
    m=Image.new("L",(sz*4,sz*4),0); px=m.load(); n=5; r=sz*2
    y,x=np.mgrid[0:sz*4,0:sz*4].astype(np.float32)
    v=(np.abs((x-r+.5)/r)**n+np.abs((y-r+.5)/r)**n)<=1
    return Image.fromarray((v*255).astype(np.uint8)).resize((sz,sz),Image.LANCZOS)

if __name__=="__main__":
    import sys; out=sys.argv[1]
    names=[("A","Роза путей",A),("B","Коридор фарватера",B),("C","Фарватер 2.0",C_),("D","Флаги «F»",D)]
    from PIL import ImageFont
    font=ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf",34)
    small=ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf",24)
    W=1700; rowh=420; sheet=Image.new("RGB",(W,80+rowh*len(names)),(18,18,31)); sd=ImageDraw.Draw(sheet)
    sd.text((30,22),"Farvater One — концепции иконки (обычная · тёмная · тонированная · на экране 60 pt)",font=font,fill=(234,234,243))
    for i,(k,title,fn) in enumerate(names):
        y0=80+i*rowh
        sd.text((30,y0+10),f"{k}. {title}",font=font,fill=(182,189,249))
        x=30
        for mode in ("light","dark","tinted"):
            im=render(fn,mode); im.save(f"{out}/{k}-{mode}.png")
            t=im.resize((330,330),Image.LANCZOS); sheet.paste(t,(x,y0+60),squircle(330)); x+=360
        # home screen mock: light and dark wallpapers, real 60pt @3x = 180px, plus 60px
        for wall in ((205,214,238),(30,30,46)):
            sd.rectangle((x,y0+60,x+150,y0+390),fill=wall)
            im=Image.open(f"{out}/{k}-light.png")
            sheet.paste(im.resize((120,120),Image.LANCZOS),(x+15,y0+90),squircle(120))
            sheet.paste(im.resize((60,60),Image.LANCZOS),(x+45,y0+260),squircle(60))
            x+=170
    sheet.save(f"{out}/sheet.png")
