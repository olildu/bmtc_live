"""Draws the app icon options as 1024 px squares. iOS rounds the corners itself."""
from PIL import Image
N=64
def new(top,bot,split=None):
    im=Image.new('RGB',(N,N));p=im.load()
    for y in range(N):
        for x in range(N):p[x,y]=top if split is None or y<split else bot
    return im
h=lambda s:tuple(int(s[i:i+2],16) for i in(1,3,5))
def rect(im,x,y,w,hh,c):
    im.paste(h(c),(x,y,x+w,y+hh))
def front(im,x,y,body='#3d63e0',dark='#2a48b0',light='#c9d6ff'):
    """Bus coming towards you, 32 x 38."""
    rect(im,x+3,y,26,1,light);rect(im,x+2,y+1,28,1,body);rect(im,x+1,y+2,30,30,body)
    rect(im,x+4,y+3,24,5,'#0b1230');rect(im,x+5,y+4,22,3,'#f0c93a')
    rect(im,x+3,y+10,26,12,'#0b1230');rect(im,x+4,y+11,24,10,'#ffe9a3');rect(im,x+4,y+11,24,3,'#fff6d0');rect(im,x+15,y+11,2,10,'#0b1230')
    rect(im,x-2,y+11,3,6,dark);rect(im,x+31,y+11,3,6,dark)
    rect(im,x+1,y+24,30,2,light)
    for q in(x+3,x+24):rect(im,q,y+27,5,3,'#ffffff')
    rect(im,x+11,y+27,10,3,'#0b1230')
    rect(im,x+1,y+32,30,2,dark);rect(im,x+4,y+34,6,4,'#0a0a0a');rect(im,x+22,y+34,6,4,'#0a0a0a')
def skyline(im,g,c='#1a2450'):
    for x,w,t in[(0,7,14),(7,8,22),(15,6,10),(43,7,12),(50,6,20),(56,8,27)]:
        rect(im,x,g-t,w,t,c)
        for i in range(1,w-1,3):
            for j in range(2,t-2,4):
                if(x+i*7+j*3)%5<2:rect(im,x+i,g-t+j,1,2,'#ffe9a3')
def road(im,g):
    rect(im,0,g,N,1,'#5a6078');rect(im,0,g+1,N,N-g-1,'#17181c')
out={}
a=new(h('#1b2550'),None);rect(a,0,22,N,42,'#243063');skyline(a,50);road(a,50);rect(a,31,55,2,4,'#f0c93a');rect(a,31,61,2,3,'#f0c93a');front(a,16,14);out['a-street']=a
b=new(h('#3d63e0'),None);front(b,16,13,'#f4f6ff','#b9c6f5','#3d63e0');out['b-blue']=b
c=new(h('#0e0e0e'),None)
for i in range(0,N,1):
    pass
rect(c,28,0,8,64,'#3d63e0');front(c,16,10);
for yy,x0,w in[(53,27,10),(54,26,12),(55,25,14),(56,25,14),(57,25,14),(58,25,14),(59,26,12),(60,27,10)]:rect(c,x0,yy,w,1,'#4ade80')
rect(c,29,55,6,4,'#ffffff');out['c-route']=c
for k,im in out.items():im.resize((1024,1024),Image.NEAREST).save(f'design/icon/{k}.png')
s=Image.new('RGB',(3*380+40,460),(40,40,40))
from PIL import ImageDraw
for i,(k,im) in enumerate(out.items()):
    for size,px,y in((300,40+i*380,30),(60,40+i*380,360)):
        m=Image.new('L',(size*4,size*4),0);ImageDraw.Draw(m).rounded_rectangle((0,0,size*4,size*4),int(size*4*.225),fill=255)
        s.paste(im.resize((size*4,size*4),Image.NEAREST).resize((size,size),Image.LANCZOS),(px,y),m.resize((size,size)))
s.save('design/icon/preview.png')
