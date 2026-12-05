# Generates assets/AppIcon.png (1024x1024, no alpha): python3 assets/make_icon.py
from PIL import Image, ImageDraw
import math
S=4096; N=1024
img=Image.new('RGB',(S,S))
top=(64,140,255); bot=(28,36,110)
d=ImageDraw.Draw(img)
for y in range(S):
    t=y/(S-1)
    d.line([(0,y),(S,y)],fill=tuple(int(top[i]*(1-t)+bot[i]*t) for i in range(3)))
cx,cy=S/2,S*0.54
# rotation arc above head
r=S*0.36; w=int(S*0.045)
a0,a1=205,335
d.arc([cx-r,cy-r,cx+r,cy+r],a0,a1,fill=(255,255,255),width=w)
# arrowheads at both ends
def head(angle,direction):
    a=math.radians(angle)
    px,py=cx+r*math.cos(a),cy+r*math.sin(a)
    tx,ty=-math.sin(a)*direction,math.cos(a)*direction  # tangent
    nx,ny=math.cos(a),math.sin(a)
    L=S*0.075; W=S*0.06
    tip=(px+tx*L,py+ty*L)
    b1=(px+nx*W,py+ny*W); b2=(px-nx*W,py-ny*W)
    d.polygon([tip,b1,b2],fill=(255,255,255))
head(a1,1); head(a0,-1)
# head
hr=S*0.215
d.ellipse([cx-hr,cy-hr,cx+hr,cy+hr],fill=(255,255,255))
# eyes looking slightly right
er=S*0.03; ex=S*0.055; ey=cy-S*0.02; off=S*0.045
for sx in (-1,1):
    x=cx+sx*ex+off
    d.ellipse([x-er,ey-er,x+er,ey+er],fill=(28,36,110))
# neck/shoulders hint
img=img.resize((N,N),Image.LANCZOS)
import os; img.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'AppIcon.png'))
