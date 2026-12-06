import sys, glob, os, colorsys, json
sys.path.insert(0,'/tmp'); import blp
import numpy as np
from PIL import Image, ImageDraw
order = {
 'DeathKnight':('DEATHKNIGHT',['DeathKnight1','DeathKnight1','DeathKnight2']),
 'DemonHunter':('DEMONHUNTER',['DemonHunter','DemonHunter','DemonHunterDevourer']),
 'Druid':('DRUID',['Druid1','Druid1','Druid2','Druid2']),
 'Evoker':('EVOKER',['Evoker','Evoker','Evoker2']),
 'Hunter':('HUNTER',['Hunter1','Hunter1','Hunter2']),
 'Mage':('MAGE',['Mage1','Mage1','Mage2']),
 'Monk':('MONK',['Monk1','Monk1','Monk2']),
 'Paladin':('PALADIN',['Paladin1','Paladin1','Paladin2']),
 'Priest':('PRIEST',['Priest1','Priest1','Priest2']),
 'Rogue':('ROGUE',['Rogue1','Rogue1','Rogue2']),
 'Shaman':('SHAMAN',['Shaman1','Shaman1','Shaman2']),
 'Warlock':('WARLOCK',['Warlock1','Warlock1','Warlock2']),
 'Warrior':('WARRIOR',['Warrior1','Warrior1','Warrior2']),
}
base='/mnt/user-data/uploads/Retail/BlizzardInterfaceArt/Interface/TALENTFRAME/TalentsClassBackground%s.BLP'
cache={}
def region(sheet, half):
    if sheet not in cache: cache[sheet]=blp.load(base%sheet)
    a=cache[sheet]
    return a[half*776:(half+1)*776, 0:1614, :3]
def accent(img):
    px=img.reshape(-1,3).astype(float)/255
    mx=px.max(1); mn=px.min(1); v=mx; s=np.where(mx>0,(mx-mn)/np.maximum(mx,1e-6),0)
    # hue
    r,g,b=px[:,0],px[:,1],px[:,2]
    h=np.zeros(len(px))
    d=np.maximum(mx-mn,1e-6)
    h=np.where(mx==r,((g-b)/d)%6,np.where(mx==g,(b-r)/d+2,(r-g)/d+4))/6
    sel=(s>0.35)&(v>np.quantile(v,0.90))
    w=(s*v**2)[sel]; hh=h[sel]
    bins=36
    hist=np.bincount((hh*bins).astype(int)%bins,weights=w,minlength=bins)
    # smooth circularly
    sm=hist+np.roll(hist,1)*0.5+np.roll(hist,-1)*0.5
    k=sm.argmax()
    center=(k+0.5)/bins
    dist=np.minimum(abs(hh-center),1-abs(hh-center))
    near=dist<1.5/bins
    hue=np.angle(np.sum(w[near]*np.exp(2j*np.pi*hh[near])))/(2*np.pi)%1
    sat=np.average(s[sel][near],weights=w[near])
    return hue, sat
out={}
cells=[]
for cls,(token,sheets) in order.items():
    seen={}
    for i,sh in enumerate(sheets):
        half=seen.get(sh,0); seen[sh]=half+1
        img=region(sh,half)
        hue,sat=accent(img)
        S=min(max(sat,0.55),0.85); V=1.0
        r,g,b=colorsys.hsv_to_rgb(hue,S,V)
        key=f'{token}{i+1}'
        out[key]=(round(r,2),round(g,2),round(b,2))
        th=Image.fromarray(img).resize((320,int(320*img.shape[0]/img.shape[1])))
        cells.append((key,th,(int(r*255),int(g*255),int(b*255))))
json.dump(out,open('/tmp/art/accents.json','w'),indent=1)
W=320+60; H=max(c[1].height for c in cells)+4
cols=4; rows=(len(cells)+cols-1)//cols
sheet=Image.new('RGB',(cols*W,rows*H),(10,10,10))
d=ImageDraw.Draw(sheet)
for n,(key,th,col) in enumerate(cells):
    x=(n%cols)*W; y=(n//cols)*H
    sheet.paste(th,(x,y))
    d.rectangle([x+322,y,x+372,y+th.height],fill=(10,10,10))
    d.rectangle([x+324,y+10,x+330,y+th.height-10],fill=col)
    d.rectangle([x+334,y+10,x+372,y+th.height-10],fill=tuple(int(c*0.15+10) for c in col))
    d.line([x+322,y,x+322,y+th.height],fill=tuple(int(c*0.35) for c in col))
    d.text((x+2,y+2),key,fill=(255,255,255))
sheet.save('/tmp/art/accents.png'); print(sheet.size)
for k,v in out.items(): print(k,v)

def mood(img):
    px=img.reshape(-1,3).astype(float)/255
    mx=px.max(1); mn=px.min(1); v=mx; s=np.where(mx>0,(mx-mn)/np.maximum(mx,1e-6),0)
    r,g,b=px[:,0],px[:,1],px[:,2]; d=np.maximum(mx-mn,1e-6)
    h=np.where(mx==r,((g-b)/d)%6,np.where(mx==g,(b-r)/d+2,(r-g)/d+4))/6
    sel=(s>0.3)&(v>0.12)
    w=(s*v)[sel]; hh=h[sel]; bins=36
    hist=np.bincount((hh*bins).astype(int)%bins,weights=w,minlength=bins)
    sm=hist+np.roll(hist,1)*0.5+np.roll(hist,-1)*0.5
    k=sm.argmax(); center=(k+0.5)/bins
    dist=np.minimum(abs(hh-center),1-abs(hh-center)); near=dist<1.5/bins
    return np.angle(np.sum(w[near]*np.exp(2j*np.pi*hh[near])))/(2*np.pi)%1
cells2=[]
for cls,(token,sheets) in order.items():
    seen={}
    for i,sh in enumerate(sheets):
        half=seen.get(sh,0); seen[sh]=half+1
        img=region(sh,half)
        h1,_=accent(img); h2=mood(img)
        th=Image.fromarray(img).resize((240,int(240*img.shape[0]/img.shape[1])))
        c1=tuple(int(x*255) for x in colorsys.hsv_to_rgb(h1,0.7,1)); c2=tuple(int(x*255) for x in colorsys.hsv_to_rgb(h2,0.7,1))
        cells2.append((f'{token}{i+1}',th,c1,c2,h1,h2))
W=240+50; H=cells2[0][1].height+2; cols=5; rows=(len(cells2)+cols-1)//cols
sh=Image.new('RGB',(cols*W,rows*H),(10,10,10)); d=ImageDraw.Draw(sh)
for n,(key,th,c1,c2,h1,h2) in enumerate(cells2):
    x=(n%cols)*W; y=(n//cols)*H; sh.paste(th,(x,y))
    d.rectangle([x+244,y+5,x+262,y+th.height-5],fill=c1); d.rectangle([x+266,y+5,x+284,y+th.height-5],fill=c2)
    d.text((x+2,y+2),key,fill=(255,255,255))
    print(key, round(h1*360), round(h2*360))
sh.save('/tmp/art/compare.png')

import re as _re
src=open('/home/claude/furiedloadoutmanager/BuildList.lua').read()
tbl={}
for cls,body in _re.findall(r'\t([A-Z]+) = \{ (\{.*\}) \},\n',src):
    tbl[cls]=[tuple(map(float,t.split(','))) for t in _re.findall(r'\{ ([^{}]+) \}',body)]
from PIL import ImageFont
tiles=[]
names={'DEATHKNIGHT':['Blood','Frost','Unholy'],'DEMONHUNTER':['Havoc','Vengeance','Devourer'],'DRUID':['Balance','Feral','Guardian','Restoration'],'EVOKER':['Devastation','Preservation','Augmentation'],'HUNTER':['Beast Mastery','Marksmanship','Survival'],'MAGE':['Arcane','Fire','Frost'],'MONK':['Brewmaster','Mistweaver','Windwalker'],'PALADIN':['Holy','Protection','Retribution'],'PRIEST':['Discipline','Holy','Shadow'],'ROGUE':['Assassination','Outlaw','Subtlety'],'SHAMAN':['Elemental','Enhancement','Restoration'],'WARLOCK':['Affliction','Demonology','Destruction'],'WARRIOR':['Arms','Fury','Protection']}
for cls,(token,sheets) in order.items():
    seen={}
    for i,sh in enumerate(sheets):
        half=seen.get(sh,0); seen[sh]=half+1
        img=region(sh,half)
        art=Image.fromarray(img).resize((270,130))
        r,g,b=tbl[token][i]; A=(int(r*255),int(g*255),int(b*255))
        T=tuple(int((c+(1-c)*0.4)*255) for c in (r,g,b))
        tile=Image.new('RGB',(90+270,130),(10,10,10)); tile.paste(art,(90,0))
        d=ImageDraw.Draw(tile)
        d.text((6,6),names[token][i][:13],fill=T)
        d.line([(6,20),(84,20)],fill=tuple(int(c*0.35+10*0.65) for c in A))
        for k,lab in enumerate(['M+','Raid','  variant','PvP']):
            y=26+k*18
            if k==1:
                d.rectangle([2,y,88,y+16],fill=tuple(int(c*0.15+10*0.85) for c in A))
                d.rectangle([2,y,3,y+16],fill=A); d.text((8,y+3),lab,fill=T)
            else:
                d.text((8,y+3),lab,fill=(220,220,220))
        d.line([(89,0),(89,130)],fill=tuple(int(c*0.35+10*0.65) for c in A))
        tiles.append(tile)
cols=4; rows=(len(tiles)+cols-1)//cols
out=Image.new('RGB',(cols*364,rows*134),(0,0,0))
for n,t in enumerate(tiles): out.paste(t,((n%cols)*364,(n//cols)*134))
out.save('/tmp/art/panel_preview.png'); print(out.size)
