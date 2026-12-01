"""Build the original fractured trunk meshes and their bark and end-grain textures."""
from collections import defaultdict
from math import atan2, cos, pi, sin, sqrt
from pathlib import Path
from random import Random
from xml.etree import ElementTree as ET

from PIL import Image

ART = Path(__file__).resolve().parents[1] / "mod/art/destructibleWorld"
SIDES = 18


def textures():
    rng = Random(3927)
    for name in ("bark", "endgrain"):
        pixels = []
        size = 256
        for y in range(size):
            for x in range(size):
                u, v = x / size, y / size
                grain = rng.uniform(-5, 5)
                if name == "bark":
                    ridge = sin(2*pi*(u*13 + .18*sin(2*pi*v) + .08*sin(6*pi*v+2*pi*u)))
                    fine = sin(2*pi*(u*41 + .16*sin(4*pi*v)))
                    tone = 12*ridge + 7*fine - 17*max(0, ridge-.5) + grain
                    base = (75, 63, 53)
                else:
                    dx, dy = u-.47, v-.51
                    angle = atan2(dy, dx)
                    radius = sqrt(dx*dx+1.12*dy*dy)
                    ring = sin(radius*205 + .65*sin(5*angle)*radius + .5*sin(28*dx))
                    crack = max(0, cos(7*angle + .45*sin(11*radius))-.992)*2000 if radius>.2 else 0
                    tone = 8*ring - 12*max(0,ring-.6) - crack + grain
                    base = (175, 133, 88)
                pixels.append(tuple(max(0,min(255,round(c+tone))) for c in base))
        image = Image.new("RGB",(size,size))
        image.putdata(pixels)
        image.save(ART / f"tree_{name}.color.png", optimize=True)


def write_mesh(stem, cap):
    positions, normals, uv = [], [], []
    faces = defaultdict(list)

    def triangle(mat, vertices, coords):
        a,b,c = vertices
        s = [b[i]-a[i] for i in range(3)]
        t = [c[i]-a[i] for i in range(3)]
        n = [s[1]*t[2]-s[2]*t[1],s[2]*t[0]-s[0]*t[2],s[0]*t[1]-s[1]*t[0]]
        length = sqrt(sum(k*k for k in n))
        for vertex, tex in zip(vertices,coords):
            idx = len(positions)
            positions.append(vertex)
            normals.append(tuple(k/length for k in n))
            uv.append(tex)
            faces[mat].extend((idx,idx,idx))

    rings = [[],[],[]]
    inner = []
    for i in range(SIDES):
        angle = 2*pi*i/SIDES
        irregular = 1+.055*sin(7*angle)+.045*cos(3*angle)
        jag = .97+.115*sin(7*angle+.2)+.055*cos(3*angle)
        levels = ((1.02,-.07),(.85,.5),(.78,jag)) if not cap else ((.79,.07),(.81,0),(.77,-.12*jag))
        for ring,(r,z) in zip(rings,levels):
            ring.append((irregular*r*cos(angle),irregular*r*sin(angle),z))
        inner.append((.57*cos(angle),.57*sin(angle),.84+.04*cos(6*angle) if not cap else -.09))

    def grain_uv(v):
        return (.5+v[0]*.46,.5+v[1]*.46)

    for i in range(SIDES):
        j = (i+1)%SIDES
        u0,u1 = i/SIDES,(i+1)/SIDES
        for level in range(2):
            a,b = rings[level][i],rings[level][j]
            c,d = rings[level+1][j],rings[level+1][i]
            for tri,tex in (((a,b,c),((u0,0),(u1,0),(u1,1))),((a,c,d),((u0,0),(u1,1),(u0,1)))):
                triangle("dwFractureBark",tri[::-1] if cap else tri,tex[::-1] if cap else tex)
        a,b,c,d = rings[2][i],rings[2][j],inner[j],inner[i]
        for tri in ((a,b,c),(a,c,d),(d,c,(0,0,-.08 if cap else .86))):
            vertices = tri[::-1] if cap else tri
            triangle("dwFractureWood",vertices,[grain_uv(v) for v in vertices])

    def tag(parent,element,**attrs):
        return ET.SubElement(parent,element,{k:str(v) for k,v in attrs.items()})

    root=ET.Element("COLLADA",xmlns="http://www.collada.org/2005/11/COLLADASchema",version="1.4.1")
    asset=tag(root,"asset")
    tag(asset,"unit",meter=1,name="meter")
    tag(asset,"up_axis").text="Z_UP"
    effects=tag(root,"library_effects")
    materials=tag(root,"library_materials")
    for name in faces:
        effect=tag(effects,"effect",id=name+"FX")
        technique=tag(tag(effect,"profile_COMMON"),"technique",sid="common")
        tag(tag(tag(technique,"lambert"),"diffuse"),"color").text="0.43 0.32 0.21 1"
        tag(tag(materials,"material",id=name,name=name),"instance_effect",url="#"+name+"FX")
    mesh=tag(tag(tag(root,"library_geometries"),"geometry",id="trunk",name=stem),"mesh")
    for source,values,axes in (("pos",positions,"XYZ"),("norm",normals,"XYZ"),("uv",uv,"ST")):
        node=tag(mesh,"source",id=source)
        tag(node,"float_array",id=source+"A",count=len(values)*len(axes)).text=" ".join(f"{n:.5f}" for v in values for n in v)
        access=tag(tag(node,"technique_common"),"accessor",source="#"+source+"A",count=len(values),stride=len(axes))
        for axis in axes:
            tag(access,"param",name=axis,type="float")
    tag(tag(mesh,"vertices",id="v"),"input",semantic="POSITION",source="#pos")
    for material,indices in faces.items():
        group=tag(mesh,"triangles",count=len(indices)//9,material=material)
        for i,(semantic,source) in enumerate((("VERTEX","v"),("NORMAL","norm"),("TEXCOORD","uv"))):
            tag(group,"input",semantic=semantic,source="#"+source,offset=i)
        tag(group,"p").text=" ".join(map(str,indices))
    scene=tag(tag(root,"library_visual_scenes"),"visual_scene",id="Scene")
    geo=tag(tag(scene,"node",id=stem,name=stem),"instance_geometry",url="#trunk")
    bind=tag(tag(geo,"bind_material"),"technique_common")
    for material in faces:
        tag(bind,"instance_material",symbol=material,target="#"+material)
    tag(tag(root,"scene"),"instance_visual_scene",url="#Scene")
    ET.indent(root)
    ET.ElementTree(root).write(ART / (stem+".dae"),encoding="utf-8",xml_declaration=True)


if __name__ == "__main__":
    textures()
    write_mesh("fracturedStump",False)
    write_mesh("fracturedButt",True)
