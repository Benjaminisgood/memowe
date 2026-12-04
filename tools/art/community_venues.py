"""Original modelled interiors and facades for the three community venues.

Blender 5: blender -b -P tools/art/community_venues.py [-- cake_birthday …]
The objects in each interior use metres, +Z up. The entrance faces Blender -Y.
"""
import math
from pathlib import Path
import sys

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import toy_mesh
from build_planet import glb
from toy_mesh import box, disk, ell, lathe, line, mesh, rod, torus

IVORY = "#ffeed4"
BRASS = "#dbab63"
DARK = "#33484b"
TEAL = "#245f59"
PALE = "#a7c5a3"
WOOD = "#955f48"
BERRY = "#be4656"
ROSE = "#eba4a2"
PLUM = "#61374d"
BLUE = "#477492"


def plank(name, x, y, z, w, d, h, color, bevel=.04):
    return box(name, (x,y,z), (w,d,h), color, bevel)


def coin(name,x,y,z,r,color, vertical=False):
    return disk(name,(x,y,z),r,r*.23,color,rotation=(math.pi/2,0,0) if vertical else None)


def accent_circle(name,x,y,z,r,color):
    return torus(name,(x,y,z),r,max(.018,r*.06),color,(math.pi/2,0,0))


def star(name,x,y,z,r, color, points=5):
    verts=[]
    for depth in [.042,-.042]:
        for i in range(2*points):
            a=math.pi*.5+i*math.pi/points; v=r*(1 if i%2==0 else .49)
            verts.append((x+v*math.cos(a),y+depth,z+v*math.sin(a)))
    n=2*points;faces=[tuple(range(n)),tuple(range(n,2*n))[::-1]]
    faces += [(i,(i+1)%n,(i+1)%n+n,i+n) for i in range(n)]
    return mesh(name,verts,faces,color)


def heart(name,x,y,z,r,color):
    outline=[]
    for i in range(32):
        a=2*math.pi*i/32
        outline.append((math.sin(a)**3, (13*math.cos(a)-5*math.cos(2*a)-2*math.cos(3*a)-math.cos(4*a))/17))
    vs=[(x+u*r,y+depth,z+v*r) for depth in [-.028,.028] for u,v in outline]
    faces=[tuple(range(32)),tuple(range(32,64))[::-1]]+[(i,(i+1)%32,(i+1)%32+32,i+32) for i in range(32)]
    return mesh(name,vs,faces,color)


def arch(name,x,y,z,width,height,color,thickness=.07):
    r=width*.5
    coords=[(x-r,y,z),(x-r,y,z+height-r)]
    coords += [(x+math.cos(math.pi-i*math.pi/18)*r,y,z+height-r+math.sin(math.pi-i*math.pi/18)*r) for i in range(19)]
    coords.append((x+r,y,z))
    return line(name,coords,thickness,color)


def arched_pane(name,x,y,z,w,h,frame,pane):
    # Silhouette and bevelled molding surround a real arch, with mullions.
    r=w*.5; shoulder=z+h-r
    yz=[(x-r,z),(x+r,z),(x+r,shoulder)]
    yz += [(x+r*math.cos(a*math.pi/20),shoulder+r*math.sin(a*math.pi/20)) for a in range(1,21)]
    mesh(name,[(a,y,b) for a,b in yz],[tuple(range(len(yz)))],pane)
    arch(name+" surround",x,y-.03,z,w,h,frame,.045)
    for dx in [-.22,.22]:
        plank("Glazing bar",x+dx*w,y-.055,z+h*.48,.028,.036,h*.92,frame,.012)
    plank("Crossbar",x,y-.055,z+h*.53,w,.037,.034,frame,.01)
    plank("Sill",x,y-.06,z,w+.14,.19,.075,frame,.022)


def small_ell(name, pos, radius, color):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=10, ring_count=6, radius=1, location=pos)
    obj=bpy.context.object;obj.scale=radius
    return toy_mesh.finish(obj,name,color,True)

def cake():
    # Hand-piped two-tier strawberry shortcake on a scalloped porcelain stand.
    lathe("Footed celadon cake stand",(0,0,0),[(.43,.00),(.46,.04),(.45,.075),(.22,.115),(.17,.18),(.20,.255),(.89,.29),(1.05,.31),(1.075,.35),(1.064,.39),(.06,.39)],"#81aa9a")
    torus("Gilded plate rim",(0,0,.37),1.056,.018,BRASS)
    def tier(radius,z,h):
        disk("Baked sponge",(0,0,z+h*.50),radius,h,"#d9a76e",bevel=.055)
        disk("Berry preserve",(0,0,z+h*.4),radius+.008,.07,"#b74a54",bevel=.018)
        disk("Whipped cream filling",(0,0,z+h*.47),radius+.022,.058,IVORY,bevel=.015)
        disk("Rosy whipped icing",(0,0,z+h*.81),radius+.025,h*.39,"#f4c7bb",bevel=.045)
        disk("Vanilla glaze",(0,0,z+h*.98),radius+.038,.09,"#fff0da",bevel=.04)
        for i in range(round(radius*35)):
            a=i*math.tau/round(radius*35);unit=.064 if radius>.6 else .048
            small_ell("Cream drip",(radius*math.cos(a),radius*math.sin(a),z+h*.915),(unit*1.02,unit*1.02,unit*(1.2+.45*math.sin(i*2.5))),"#fff0da")
    tier(.81,.392,.49)
    tier(.49,.936,.27)
    def berry(x,y,z,s,tilt):
        coords=[];faces=[];segments=15; rings=10
        for j in range(rings+1):
            t=j/rings; theta=t*math.pi
            radial=max(.001,math.sin(theta))**.76*(.82+.41*t)*s
            for i in range(segments):
                a=i*math.tau/segments
                coords.append((x+radial*math.cos(a)+tilt*(1-t),y+radial*.9*math.sin(a),z+s*2.45*(1-t)))
        for j in range(rings):
            for i in range(segments):
                b=j*segments+i;c=j*segments+(i+1)%segments
                faces.append((b,c,c+segments,b+segments))
        mesh("Fresh strawberry",coords,faces,"#ce3347",True)
        for j in [2,4,6,8]:
            for i in range(6):
                a=(i+j*.30)*math.tau/6;t=j/10;radial=math.sin(t*math.pi)**.76*(.82+.41*t)*s
                small_ell("Strawberry seed",(x+(radial+.002)*math.cos(a)+tilt*(1-t),y+(radial*.9+.002)*math.sin(a),z+s*2.45*(1-t)),(.009,.009,.015),"#ffcf8a")
        for i in range(4):
            a=i*math.pi/2
            ell("Strawberry leaf",(x+.07*math.cos(a),y+.07*math.sin(a),z+.018),(.077,.032,.019),TEAL,(0,-.16,a))
    def swirl(x,y,z,s):
        for i in range(6):
            a=i*math.tau/6
            small_ell("Piped vanilla cream",(x+s*.43*math.cos(a),y+s*.43*math.sin(a),z+s*.53),(s*.67,s*.67,s*.75),IVORY)
        ell("Icing peak",(x+.02,y,z+s*1.1),(s*.45,s*.43,s*.53),"#fff2dd")
    for i in range(10):
        a=math.tau*i/10; x=.658*math.cos(a);y=.658*math.sin(a)
        if i%2:berry(x,y,.93,.105,.018)
        else:swirl(x,y,.924,.098)
    berry(-.20,-.08,1.245,.155,-.026);berry(.16,-.17,1.245,.13,.025);swirl(.29,.08,1.24,.105)
    for x,y,h,col in [(-.20,.23,.38,"#85b3ac"),(.075,.21,.55,"#eba3b4")]:
        disk("Birthday candle",(x,y,1.24+h/2),.047,h,col,bevel=.015)
        pts=[(x+.049*math.cos(i/6),y+.049*math.sin(i/6),1.25+i*h/70) for i in range(68)]
        line("Spiral icing stripe",pts,.009,IVORY)
        rod("Wick",(x,y,1.24+h),(x,y,1.27+h),.009,DARK)
        ell("Candle flame",(x+.009,y,1.33+h),(.043,.039,.085),"#ffb444")


def frame(x,y,z,w,h,bg=PLUM):
    plank("Carved gallery frame",x,y,z,w+.13,.12,h+.13,BRASS)
    plank("Mat board",x,y-.072,z,w+.033,.036,h+.036,IVORY,.018)
    plank("Painted canvas",x,y-.10,z,w-.07,.025,h-.07,bg,.012)
    return y-.123


def painting(x,y,z,w,h):
    y=frame(x,y,z,w,h,"#afc7ad")
    coin("Evening sun",x+w*.19,y-.02,z+h*.15,w*.12,"#efad80",True)
    for dx,dz,scale,c in [(-.17,-.17,.31,"#6a9285"),(.18,-.19,.25,"#476e6a")]:
        pts=[(x+(dx-scale)*w,y-.048,z-h*.37),(x+dx*w,y-.048,z+dz*h+scale*h),(x+(dx+scale)*w,y-.048,z-h*.37)]
        mesh("Landscape hills",pts,[(0,1,2)],c)
    plank("Golden field",x,y-.052,z-h*.32,w*.89,.028,h*.11,"#cba66c",.012)


def plant(x,y,z,scale=1):
    lathe("Stoneware planter",(x,y,z),[(.18*scale,0),(.21*scale,.05*scale),(.27*scale,.49*scale),(.29*scale,.51*scale),(.28*scale,.56*scale)],"#da9274")
    for i in range(7):
        a=i*math.tau/7
        start=(x,y,z+.48*scale);end=(x+math.cos(a)*.25*scale,y+math.sin(a)*.25*scale,z+(.85+.17*math.sin(i*1.8))*scale)
        rod("Leaf stalk",start,end,.014*scale,TEAL)
        ell("Rubber plant foliage",end,(.28*scale,.12*scale,.045*scale),["#5d8d78","#7fa787","#38786a"][i%3],(0,.30,a))


def base_room(color,floor):
    plank("Interior plinth",0,0,-.18,7.4,5.65,.34,WOOD,.14)
    plank("Floor",0,0,-.025,7.3,5.5,.22,floor,.12)
    plank("Back wall",0,2.56,1.9,7.30,.26,3.90,color,.09)
    plank("Lower wall rail",0,2.36,.68,7.20,.22,.12,BRASS)
    plank("Skirting",0,2.36,.18,7.16,.22,.18,WOOD)
    plank("Top cornice",0,2.47,3.78,7.55,.42,.19,IVORY,.075)
    for x in [-3.52,3.52]:
        plank("Cutaway side wall",x,-.04,.42,.20,5.29,.74,color,.09)
        plank("Cutaway rail",x,-.04,.81,.25,5.29,.07,BRASS,.035)
    for ix in range(-3,4):
        plank("Wainscot molding",ix,2.377,.43,.026,.038,.34,IVORY,.008)


def pendant(x,y,h,shade):
    rod("Suspended cord",(x,y,h),(x,y,3.85),.016,DARK)
    lathe("Spun metal shade",(x,y,h),[(.015,.00),(.29,.012),(.32,.055),(.29,.115),(.10,.27),(.07,.29)],shade)
    disk("Pendant diffuser",(x,y,h+.02),.263,.025,IVORY,bevel=.009)


def museum_room():
    base_room("#497a70","#d6b698")
    for i in range(-5,6):
        plank("Floor joint",i*.69,0,.089,.014,5.15,.006,"#ba9b81",.002)
    # Recessed arch gallery: dark velvety fabric, gilt decorative arch and stars.
    plank("Velvet hanging",0,2.356,2.10,2.45,.13,2.60,"#774252",.07)
    arch("Gold archivolt",0,2.242,.89,2.20,2.43,BRASS,.046)
    for x,z,r in [(-.66,2.52,.075),(.53,2.69,.08),(-.30,2.89,.048),(.79,2.18,.04)]:
        star("Embroidered star",x,2.24,z,r,BRASS)
    for x in [-2.22,2.22]:
        painting(x,2.31,2.13,1.10,.88)
        plank("Picture lamp",x,2.08,2.83,.69,.19,.11,BRASS)
        rod("Lamp bracket",(x,2.30,2.75),(x,2.08,2.83),.025,BRASS)
    plank("Runner",0,-.62,.094,2.67,3.84,.035,PLUM,.12)
    for x in [-1.21,1.21]:plank("Carpet piping",x,-.62,.117,.025,3.56,.012,BRASS,.005)
    disk("Raised dais",(0,.06,.157),1.21,.14,TEAL)
    disk("Gilt foot ring",(0,.06,.265),.89,.095,BRASS)
    lathe("Fluted exhibit plinth",(0,.06,.31),[(.79,0),(.74,.14),(.67,.20),(.65,.73),(.78,.79),(.82,.84)],"#51867b")
    for i in range(28):
        a=math.tau*i/28
        rod("Gilded fluting",(.661*math.cos(a),.06+.661*math.sin(a),.51),(.661*math.cos(a),.06+.661*math.sin(a),1.016),.0105,BRASS)
    disk("Exhibit top",(0,.06,1.19),.91,.105,"#f1d3a9",bevel=.033)
    for x in [-2.24,2.23]:
        plank("Side cabinet",x,1.15,.44,1.46,.84,.68,"#7b4e46")
        plank("Case top",x,1.15,.84,1.54,.90,.12,BRASS)
        plank("Felt tray",x,1.15,.915,1.37,.72,.036,"#aa7777")
    for i in [-1,0,1]:
        coin("Memento medallion",-2.26+i*.31,1.17,1.06,.13,BRASS,True)
        star("Medal stamp",-2.26+i*.31,1.137,1.06,.072,"#f5d4a2")
    for i,c in enumerate([ROSE,PALE,BRASS]):
        plank("Travel scrapbook",2.20,1.18,.965+i*.084,.69-i*.045,.48,.076,c,.026)
    plant(-2.98,-.15,.085,.89);plant(2.92,-.25,.085,.69)


def parcel(x,y,z,w,c):
    plank("Gift box",x,y,z+w*.35,w,w*.72,w*.69,c,.052)
    plank("Parcel lid",x,y,z+w*.70,w*1.05,w*.78,w*.13,c,.035)
    plank("Ribbon",x,y,z+w*.78,w*.18,w*.79,.025,IVORY,.008)
    plank("Vertical ribbon",x,y-w*.365,z+w*.34,w*.18,.022,w*.66,IVORY,.006)
    for dx in [-1,1]:
        loop=torus("Ribbon bow",(x+dx*w*.09,y,z+w*.84),w*.09,w*.019,BRASS,(.85,dx*.55,0))


def shop_room():
    base_room("#efb0a0","#efdabb")
    for ix in range(-4,5):
        for iy in [-2,-1,0,1,2]:
            if (ix+iy)%2==0:plank("Terrazzo check",ix*.79,iy*.93,.089,.785,.923,.014,"#e2b8aa",.011)
    for side in [-1,1]:
        x=side*2.08
        plank("Shelving back",x,2.31,2.0,1.64,.17,2.44,"#a6bcac",.1)
        for z in [1.13,1.87,2.61]:
            plank("Merchandise shelf",x,2.05,z,1.76,.6,.11,IVORY)
            for i,c in enumerate([BERRY,"#81a39d"]):
                parcel(x+(.34 if i else -.35),2.07,z+.06,.43+i*.062,c)
    arch("Painted shop niche",0,2.32,.77,1.87,2.59,IVORY,.096)
    coin("Shop roundel",0,2.31,2.67,.43,"#5d8f81",True)
    star("Shop star",0,2.21,2.68,.26,IVORY)
    # Scalloped pink shop counter and a dark display easel in its centre.
    plank("Counter kickplate",0,.0,.19,4.7,1.5,.20,"#8b6660")
    plank("Striped counter",0,.0,.59,4.75,1.55,.76,"#df8e80",.12)
    for i in range(-8,9):
        plank("Counter flutes",i*.262,-.779,.60,.046,.04,.58,"#efae99",.018)
    plank("Countertop",0,.0,1.035,4.93,1.72,.18,IVORY,.09)
    for x in [-1.9,1.9]:pendant(x,.33,2.83,"#7ca89a")
    parcel(-1.82,.17,1.14,.63,TEAL);parcel(-1.36,.28,1.14,.42,ROSE)
    for i in range(3):coin("Till coins",1.72,.16,1.152+.051*i,.21,BRASS)
    lathe("Brass shop bell",(1.46,-.22,1.15),[(.24,0),(.25,.04),(.19,.08),(.15,.20),(.095,.25),(.015,.26)],BRASS)
    ell("Bell button",(1.46,-.22,1.45),(.06,.06,.045),PLUM)


def tasks_room():
    base_room("#819caa","#cdb296")
    for ix in range(-4,5):
        plank("Ledger floor joint",ix*.78,0,.09,.012,5.20,.008,"#a88b75",.002)
    plank("Office noticeboard surround",.12,2.30,2.15,4.44,.18,2.63,WOOD,.12)
    plank("Office cork",.12,2.18,2.15,4.20,.10,2.40,"#cda67c",.09)
    for x,z,ang,c in [(-1.34,2.40,-.09,IVORY),(1.49,2.29,.08,"#d4dfbb"),(-1.34,1.61,.06,"#f4c7bc"),(1.45,1.60,-.1,IVORY)]:
        box("Pinned note",(x,2.095,z),(.53,.065,.61),c,.021,(0,ang,0))
        ell("Notice pin",(x,2.051,z+.22),(.039,.026,.039),"#a75d4c")
        for j in range(2):plank("Handwritten line",x,2.052,z-.02-.10*j,.30-.07*j,.012,.018,"#9c806b",.005)
    for x in [-2.68,2.83]:
        arched_pane("Sorting office window",x,2.30,.96,.85,1.92,IVORY,"#a4c5c1")
    plank("Desk base",0,-.01,.48,3.46,.96,.79,TEAL)
    plank("Mahogany writing desk",0,-.01,.96,3.64,1.15,.18,WOOD,.08)
    plank("Desk blotter",0,-.10,1.065,2.26,.71,.027,"#577d70",.036)
    for i in range(4):
        plank("Task envelope",-1.17,.08,1.11+i*.034,.52,.36,.032,IVORY,.006)
    disk("Rubber stamp base",(1.37,.04,1.10),.16,.078,BRASS)
    lathe("Stamp handle",(1.37,.04,1.14),[(.12,0),(.11,.04),(.076,.10),(.12,.18),(.13,.21),(.09,.25)],"#995e4d")
    for x in [-2.66,2.64]:pendant(x,.24,3.04,"#7496a1")
    plant(-2.74,-.43,.087,.87)
    coin("Wall clock",2.73,2.16,3.06,.30,IVORY,True)
    accent_circle("Clock rim",2.73,2.10,3.06,.32,BRASS)
    line("Clock hands",[(2.58,2.07,3.04),(2.73,2.07,3.06),(2.73,2.07,3.23)],.019,DARK)


def teapot(x,y,z,s=1):
    lathe("Celadon teapot",(x,y,z),[(.19*s,0),(.30*s,.035*s),(.40*s,.23*s),(.35*s,.41*s),(.23*s,.48*s),(.21*s,.49*s)],"#6f9f94")
    lathe("Teapot lid",(x,y,z+.48*s),[(.25*s,0),(.24*s,.04*s),(.10*s,.10*s),(.062*s,.108*s)],"#96b7a5")
    ell("Lid finial",(x,y,z+.634*s),(.057*s,.057*s,.041*s),BRASS)
    line("Curved pouring spout",[(x-.24*s,y,z+.14*s),(x-.43*s,y,z+.22*s),(x-.54*s,y,z+.42*s),(x-.63*s,y,z+.44*s)],.075*s,"#6f9f94")
    handle=torus("Tea pot handle",(x+.36*s,y,z+.26*s),.20*s,.049*s,"#55877f",(math.pi/2,0,0))
    for off in [-.68,.68]:
        u=x+off*s;v=y-.38*s
        disk("Cup saucer",(u,v,z+.025*s),.203*s,.041*s,"#e2bc86")
        lathe("Tea bowl",(u,v,z+.054*s),[(.078*s,0),(.096*s,.047*s),(.152*s,.141*s),(.148*s,.158*s),(.122*s,.143*s)],IVORY)
        disk("Hot tea",(u,v,z+.19*s),.121*s,.013*s,"#a06036")

def tea_room():
    base_room("#b7bd9a","#d8b98f")
    # Indigo cloth, two low chairs and a round table for the pair.
    torus("Round woven rug border",(0,-.28,.112),1.74,.035,"#c18f6a")
    disk("Round woven rug",(0,-.28,.103),1.74,.025,"#d6ab8b")
    for side in [-1,1]:
        x=side*1.65
        for dx in [-.22,.22]:
            for dy in [-.19,.19]:rod("Seat legs",(x+dx,dy-.10,.13),(x+dx,dy-.10,.56),.041,WOOD)
        plank("Seat cushion",x,-.1,.61,.73,.65,.16,"#6c8276",.077)
        plank("Bentwood seat back",x,.22,.93,.73,.088,.54,WOOD,.07)
    disk("Tea table foot",(0,.12,.23),.55,.25,"#846345")
    lathe("Tea table stem",(0,.12,.35),[(.35,0),(.24,.15),(.22,.53),(.40,.60)],WOOD)
    disk("Low round table",(0,.12,1.00),1.47,.15,WOOD)
    disk("Table braid",(0,.12,1.083),1.38,.04,"#bb9670")
    teapot(-.80,.11,1.11,.6)
    for x in [-1.71,1.71]:
        arched_pane("Paper and timber window",x,2.31,.85,1.46,2.32,"#856b50","#a5c5b7")
    plank("Indigo hanging scroll",0,2.33,2.03,1.0,.13,2.2,"#5f8682",.035)
    for z in [1.03,3.10]:plank("Scroll rod",0,2.22,z,1.21,.12,.08,BRASS,.027)
    for dx,dz,r in [(-.20,-.08,.19),(.073,.25,.25),(-.16,.54,.11)]:
        ell("Handpainted tea leaf",(dx,2.249,2+dz),(r,.016,r*.43),"#d4c398",(0,-.51,0))
    for x in [-2.5,2.5]:
        line("Lantern cord",[(x,.2,3.89),(x,.2,3.20)],.014,WOOD)
        ell("Paper lantern",(x,.2,2.90),(.35,.35,.41),IVORY)
        for dz in [-.28,-.14,.0,.14,.28]:
            torus("Bamboo rib",(x,.2,2.90+dz),math.sqrt(1-(dz/.41)**2)*.348,.012,"#c4a179")
    plant(-2.8,.59,.085,1.34);plant(2.83,.73,.085,.94)

def tea_facade():
    plank("Stone footing",0,0,.13,2.94,2.25,.23,"#bbaa88",.10)
    plank("Tea house",0,.08,.91,2.65,1.89,1.42,"#d9b98f",.12)
    for x in [-1.19,1.19]:plank("Corner timber",x,-.86,.95,.12,.13,1.51,"#846951")
    for x in [-.87,.87]:arched_pane("Tea windows",x,-.89,.47,.56,.86,IVORY,"#729c90")
    arched_pane("Tea room entry",0,-.91,.24,.7,1.25,WOOD,"#759b87")
    disk("Low hip roof",(0,.07,1.84),1.99,.47,"#728f83",r2=.64,vertices=4,rotation=(0,0,math.pi/4))
    teapot(0,.07,2.07,.97)
    for x in [-1.07,1.07]:
        ell("Paper lantern",(x,-1.0,1.45),(.122,.12,.17),"#faf0cf")
        bush_pot(x,-1.06)


def facade(kind):
    # Architectural signs sit on the roofs: an orrery, folded gift, and clock.
    w=2.75; d=1.95; y0=-d*.5
    wall,trim,roof={"museum":("#efa99c",TEAL,"#467e74"),"shop":("#e7b096","#739c90","#cd776d"),"tasks":("#9fb7b6","#467071","#527b92")}[kind]
    plank("Stone footing",0,0,.102,w+.23,d+.35,.20,"#cdb797",.09)
    plank("Main volume",0,.04,.96,w,d,1.65,wall,.13)
    plank("Stone cornice",0,.04,1.84,w+.19,d+.19,.13,IVORY,.06)
    for x in [-1.19,1.19]:
        plank("Pilaster",x,y0-.015,1.02,.13,.16,1.49,IVORY,.035)
        plank("Pilaster cap",x,y0-.05,1.72,.20,.21,.10,BRASS,.03)
    for x in [-.79,.79]:arched_pane("Street window",x,y0-.065,.49,.48,.93,IVORY,"#5c9292")
    arch("Door arch",0,y0-.08,.22,.65,1.33,IVORY,.055)
    arched_pane("Double doors",0,y0-.072,.22,.62,1.27,"#72594b","#68918b")
    plank("Door step",0,y0-.28,.12,1.13,.5,.19,"#c9aa86",.05)
    for x in [-1.13,1.13]:bush_pot(x,y0-.24)
    if kind=="museum":
        lathe("Observatory lantern",(0,0,1.91),[(1.15,0),(1.10,.11),(.93,.2),(.93,.33),(.83,.44),(.73,.53),(.50,.69),(.26,.78),(.1,.79)],roof)
        for i in range(10):
            a=i*math.tau/10
            line("Dome seam",[(.94*math.cos(a),.94*math.sin(a),2.18),(.74*math.cos(a),.74*math.sin(a),2.42),(.25*math.cos(a),.25*math.sin(a),2.66)],.018,BRASS)
        ball=ell("Orrery globe",(0,0,2.86),(.19,.19,.19),BRASS)
        torus("Celestial orbit",(0,0,2.86),.31,.028,IVORY,(.64,.52,0))
    elif kind=="shop":
        plank("Gift roof",0,.04,1.97,w+.09,d+.11,.20,roof)
        for ix in range(-5,6):
            x=ix*.226;c=IVORY if ix%2 else "#ca766c"
            box("Striped canopy",(x,y0-.24,1.51),(.226,.66,.105),c,.025,(.24,0,0))
            ell("Scallop",(x,y0-.54,1.425),(.113,.060,.093),c)
        parcel(0,.05,2.08,.77,"#88b6a8")
    else:
        for x in [-.75,.75]:
            box("Hipped roof",(x,0,1.96),(1.52,2.10,.16),roof,.055,(0,.19 if x>0 else -.19,0))
        plank("Clocktower",0,.12,2.21,.80,.77,.85,wall,.065)
        coin("Clock face",0,-.288,2.30,.275,IVORY,True)
        accent_circle("Clock bezel",0,-.32,2.30,.285,BRASS)
        line("Clock hands",[(-.145,-.352,2.28),(0,-.352,2.30),(.068,-.352,2.46)],.016,DARK)
        disk("Tower cupola",(0,.12,2.72),.65,.29,roof,r2=.15,vertices=4,bevel=.035,rotation=(0,0,math.pi/4))
        rod("Flag pole",(0,.12,2.81),(0,.12,3.04),.025,BRASS)
        mesh("Mail pennant",[(0,.12,3.03),(.31,.12,2.98),(0,.12,2.91)],[(0,1,2)],ROSE)


def bush_pot(x,y):
    disk("Pot",(x,y,.37),.15,.31,"#c58c72",r2=.20)
    ell("Topiary",(x,y,.64),(.23,.21,.22),"#739b80")


builders={"venue_paired":tea_room,"street_venue_paired":tea_facade,"cake_birthday":cake,"venue_museum":museum_room,"venue_shop":shop_room,"venue_tasks":tasks_room,
          **{f"street_venue_{k}":lambda k=k:facade(k) for k in ("museum","shop","tasks")}}
if __name__=="__main__":
    chosen=sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else list(builders)
    target=Path(__file__).resolve().parents[2]/"mobile"/"assets"/"explorer_models"
    for name in chosen:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        toy_mesh._mats.clear();builders[name]();glb(target/f"{name}.glb",None)
        print(name,flush=True)
