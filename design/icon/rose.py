import sys, numpy as np
from PIL import Image, ImageDraw, ImageFilter
sys.argv=[sys.argv[0]]; from concepts import *
def rose(mode):
    fg=layer(); d=ImageDraw.Draw(fg); C=(512,512)
    lav=H(0xB6BDF9,170 if mode=="light" else 140); ray=H(0xD7DBFC,240)
    for k in range(24): dot(d,polar(C,k*15+7.5,368),17,lav)
    for ang,L in ((140,245),(198,200),(282,262),(332,205)):
        line(d,C,polar(C,ang,L),46,ray); dot(d,polar(C,ang,L),35,H(0xFFFFFF))
    for i in range(3):
        a0=104+i*64; line(d,polar(C,243,a0),polar(C,243,a0+12),34,H(0xE2574C))
    g=polar(C,45,312)
    glow=layer(); gd=ImageDraw.Draw(glow); line(gd,C,g,110,H(0x4CDF96,120)); dot(gd,g,100,H(0x4CDF96,120))
    fg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(36*S)))
    line(d,C,g,66,H(0x4CDF96)); dot(d,g,58,H(0x4CDF96))
    dot(d,C,80,H(0xFFFFFF)); dot(d,C,36,H(0x1125D5 if mode!="tinted" else 0x000000))
    return fg
def out(mode):
    fg=rose(mode)
    if mode=="light": bg=grad(0x2A3EF0,0x0A1270)
    elif mode=="dark": bg=grad(0x23253D,0x0C0D18)
    else:
        bg=Image.new("RGBA",(N,N),(0,0,0,255))
        a=np.array(fg).astype(np.float32); lum=a[...,0]*.3+a[...,1]*.59+a[...,2]*.11
        lum=np.clip(lum*1.15+(a[...,1]>200)*30,0,255)   # leading ray stays brightest
        fg=Image.fromarray(np.dstack([lum,lum,lum,a[...,3]]).astype(np.uint8),"RGBA")
    bg.alpha_composite(fg); return bg.convert("RGB").resize((1024,1024),Image.LANCZOS)
ims={m:out(m) for m in ("light","dark","tinted")}
for m,im in ims.items(): im.save(f"rose-{m}.png")
sheet=Image.new("RGB",(1560,560),(18,18,31))
for i,m in enumerate(("light","dark","tinted")):
    sheet.paste(ims[m].resize((400,400),Image.LANCZOS),(30+i*430,30),squircle(400))
x=30
for wall in ((205,214,238),(30,30,46)):
    ImageDraw.Draw(sheet).rectangle((x,450,x+740,540),fill=wall)
    for j,sz in enumerate((60,80)):
        sheet.paste(ims["light"].resize((sz,sz),Image.LANCZOS),(x+30+j*120,455+(80-sz)//2),squircle(sz))
    sheet.paste(ims["dark"].resize((60,60),Image.LANCZOS),(x+300,465),squircle(60))
    sheet.paste(ims["tinted"].resize((60,60),Image.LANCZOS),(x+400,465),squircle(60))
    x+=760
sheet.save("rose-sheet.png")
