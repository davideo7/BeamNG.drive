"""Build the original broken pieces, rubble heaps and their textures and materials.

Every piece lies along x with its centre at the origin and its thin side along z,
which is how the mod lets it tumble and settle. Node names must not end in a digit:
the importer reads a trailing number as a level-of-detail size.
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image

ART = Path(__file__).resolve().parents[1] / "mod/art/destructibleWorld"


# ---------------------------------------------------------------- textures

def value_noise(rng, height, width, rows, cols):
    """Smooth noise in 0-1 that tiles in both directions."""
    grid = rng.random((rows, cols))
    y, x = np.arange(height)*rows/height, np.arange(width)*cols/width
    y0, x0 = y.astype(int), x.astype(int)
    fy, fx = y-y0, x-x0
    fy, fx = (fy*fy*(3-2*fy))[:, None], (fx*fx*(3-2*fx))[None, :]
    y1, x1 = (y0+1) % rows, (x0+1) % cols
    top = grid[np.ix_(y0, x0)]*(1-fx)+grid[np.ix_(y0, x1)]*fx
    low = grid[np.ix_(y1, x0)]*(1-fx)+grid[np.ix_(y1, x1)]*fx
    return top*(1-fy)+low*fy


def layered(rng, height, width, layers):
    return sum(w*(value_noise(rng, height, width, r, c)-.5) for r, c, w in layers)


def step(x, lo, hi):
    x = np.clip((x-lo)/(hi-lo), 0, 1)
    return x*x*(3-2*x)


def blend(a, b, t):
    return a*(1-t[..., None])+np.asarray(b, float)*t[..., None]


def tone(colour, *shades):
    return np.asarray(colour, float)*np.clip(1+sum(shades), 0, 2)[..., None]


def save_colour(name, rgb):
    # Fewer shades make the file a good deal smaller and cannot be told apart in the game.
    rgb = np.round(np.clip(rgb, 0, 255)/5)*5
    Image.fromarray(np.uint8(np.clip(rgb, 0, 255))).save(ART / f"{name}.color.png", optimize=True)


def save_normal(name, height, strength):
    """Tangent space, y up. height is in pixels of the full-size texture."""
    dx = (np.roll(height, -1, 1)-np.roll(height, 1, 1))*.5*strength
    dy = (np.roll(height, -1, 0)-np.roll(height, 1, 0))*.5*strength
    n = np.dstack([-dx, dy, np.ones_like(dx)])
    n = n[::2, ::2]+n[1::2, ::2]+n[::2, 1::2]+n[1::2, 1::2]
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    n = np.round((n*.5+.5)*255/4)*4
    Image.fromarray(np.uint8(np.clip(n, 0, 255))).save(ART / f"{name}.normal.png", optimize=True)


# The wood sheet holds eight boards, one above the other, with the grain along u.
FRESH, PINE, GREY, STAIN, WHITE, RED, BARK, BROWN = range(8)


def wood_sheet(rng):
    size, strip = 512, 64
    rgb, height = np.zeros((size, size, 3)), np.zeros((size, size))
    bases = {FRESH: (196, 154, 102), PINE: (152, 112, 72), GREY: (128, 121, 111), STAIN: (84, 58, 40),
             WHITE: (205, 201, 190), RED: (128, 48, 38), BARK: (74, 62, 52), BROWN: (118, 84, 54)}
    for row, base in bases.items():
        warp = 9*layered(rng, strip, size, ((2, 3, 1), (3, 7, .5)))
        v = np.arange(strip)[:, None]+warp
        rings = np.sin(v*rng.uniform(.45, .7)+4*value_noise(rng, strip, size, 2, 4))
        fibre = layered(rng, strip, size, ((32, 6, .6), (64, 12, .55), (64, 40, .25)))
        cloud = layered(rng, strip, size, ((2, 5, .5), (4, 13, .3)))
        cracks = step(value_noise(rng, strip, size, 21, 5), .80, .93)
        if row == BARK:
            plates = np.abs(np.sin(v*.33+5*value_noise(rng, strip, size, 3, 9)))*value_noise(rng, strip, size, 8, 14)
            rgb[row*strip:(row+1)*strip] = tone(base, .9*(plates-.35), .5*fibre)
            height[row*strip:(row+1)*strip] = 5*plates+fibre
            continue
        rough = 1.6 if row in (GREY, FRESH) else 1
        bare = tone(base if row not in (WHITE, RED) else bases[GREY], .07*rings, .34*rough*fibre, .30*cloud, -.55*cracks)
        for _ in range(0 if row in (WHITE, RED) else 2):
            kx, ky, r = rng.uniform(40, size-40), rng.uniform(14, strip-14), rng.uniform(3, 5.5)
            y, x = np.mgrid[0:strip, 0:size]
            d = np.hypot((x-kx)/1.5, y-ky)/r
            bare *= (1-.42*np.exp(-(d*.9)**4)-.10*np.exp(-((d-1.6)/.5)**2))[..., None]
        relief = .5*rings+1.6*fibre-2.6*cracks
        if row in (WHITE, RED):
            # Paint stays on in flakes, worn along the grain and at the edges of the board.
            edge = np.minimum(np.arange(strip), strip-1-np.arange(strip))[:, None]
            wear = value_noise(rng, strip, size, 9, 9)*.5+value_noise(rng, strip, size, 24, 22)*.35+.5*fibre+.25*np.exp(-edge/4)
            paint = 1-step(wear, .50, .56)
            bare = bare*(1-paint[..., None])+tone(base, .10*cloud, .10*fibre, -.25*cracks)*paint[..., None]
            relief += 1.3*paint
        rgb[row*strip:(row+1)*strip], height[row*strip:(row+1)*strip] = bare, relief
    save_colour("wood", rgb)
    save_normal("wood", height, .55)


# Quarters of the masonry sheet: (u, v) of the lower left corner. Bricks come in two columns of eight.
CAST, BROKEN, BRICKS, MORTAR = (0, .5), (.5, .5), (0, 0), (.5, 0)


def pebbles(rng, size, count, low, high):
    """Stones set in a surface: their shade and their height."""
    shade, height = np.zeros((size, size)), np.zeros((size, size))
    y, x = np.mgrid[0:size, 0:size]
    for _ in range(count):
        cx, cy, r = rng.uniform(0, size), rng.uniform(0, size), rng.uniform(low, high)
        dx, dy = (x-cx+size/2) % size-size/2, (y-cy+size/2) % size-size/2
        # Crushed stone is angular: the area inside five or six straight edges, with a tilted top.
        sides = rng.integers(4, 7)
        angles = np.arange(sides)*2*np.pi/sides+rng.uniform(-.45, .45, sides)+rng.uniform(0, 6)
        d = np.max([(dx*np.cos(a)+dy*np.sin(a))/(r*rng.uniform(.55, 1)) for a in angles], 0)
        inside = d < 1
        tilt = (dx*np.cos(angles[0])+dy*np.sin(angles[0]))/r
        shade[inside] = rng.uniform(-1, 1)+.5*tilt[inside]
        height[inside] = r*(np.minimum(1, (1-d[inside])*2.5)*.75+.25*tilt[inside]+.25)
    return shade, height


def masonry_sheet(rng):
    half = 256
    rgb, height = np.zeros((512, 512, 3)), np.zeros((512, 512))
    fine = layered(rng, half, half, ((64, 64, .5), (128, 128, .6)))
    cloud = layered(rng, half, half, ((3, 3, .6), (8, 8, .4), (20, 20, .25)))
    pits = step(value_noise(rng, half, half, 60, 60), .83, .92)
    stain = step(value_noise(rng, half, half, 3, 9), .55, .95)
    rgb[:half, :half] = tone((158, 154, 146), .22*cloud, .10*fine, -.30*pits, -.12*stain)
    height[:half, :half] = 1.0*fine+1.5*cloud-3*pits

    shade, stones = pebbles(rng, half, 520, 3, 10)
    set_in = (stones > 0).astype(float)
    grain = layered(rng, half, half, ((128, 128, .8), (50, 50, .5)))
    broken = blend(tone((146, 140, 130), .30*grain, .22*cloud), (0, 0, 0), np.zeros((half, half)))
    stone = tone((134, 124, 112), .26*shade, .14*grain)
    broken = broken*(1-set_in[..., None])+stone*set_in[..., None]
    broken *= (1-.35*step(-stones-3*grain, .4, 1.6)*(1-set_in))[..., None]
    rgb[:half, half:], height[:half, half:] = broken, .8*stones+2.5*grain+3*cloud

    for col in range(2):
        for row in range(8):
            y0, x0 = half+row*32, col*128
            fired = layered(rng, 32, 128, ((2, 5, .7), (5, 14, .5), (16, 64, .5)))
            hue = rng.uniform(0, 1)
            colour = np.array((146, 86, 68))*(1-hue)+np.array((116, 68, 56))*hue+rng.uniform(-9, 9)
            spots = step(value_noise(rng, 32, 128, 12, 40), .80, .95)
            smear = step(value_noise(rng, 32, 128, 5, 9), .74, .92)
            brick = tone(colour, .26*fired, -.35*spots)
            rgb[y0:y0+32, x0:x0+128] = blend(brick, (168, 158, 144), .55*smear)
            height[y0:y0+32, x0:x0+128] = 2.4*fired-2*spots+1.2*smear

    sandy = layered(rng, half, half, ((128, 128, .9), (32, 32, .5), (7, 7, .5)))
    rgb[half:, half:], height[half:, half:] = tone((172, 163, 148), .20*sandy), 3*sandy
    save_colour("masonry", rgb)
    save_normal("masonry", height, .45)


def rubble_sheet(rng):
    """Dust, grit and small bits of everything. Tiles, about 2.5 m across."""
    size = 512
    grain = layered(rng, size, size, ((256, 256, .8), (90, 90, .5)))
    cloud = layered(rng, size, size, ((5, 5, .7), (13, 13, .5), (31, 31, .3)))
    rgb = tone((128, 119, 106), .20*grain, .34*cloud)
    height = 2.5*grain+5*cloud
    for count, low, high, colour, spread in ((1500, 1.5, 4, (126, 119, 108), .20), (420, 4, 9, (134, 128, 118), .20),
                                             (150, 3, 8, (124, 82, 68), .14), (46, 9, 17, (132, 127, 118), .16)):
        shade, stones = pebbles(rng, size, count, low, high)
        inside = stones > 0
        soft = np.roll(stones, (3, 2), (0, 1)) > 0
        rgb[soft & ~inside] *= .72                      # a little shadow beside each piece
        # Thin dust lies over most of it.
        piece = tone(colour, spread*shade, .16*grain, .10*(stones/high-.5))
        dusty = .30+.6*step(cloud, -.15, .4)
        piece = blend(piece, (128, 120, 108), dusty)
        rgb[inside] = piece[inside]
        height = np.where(inside, np.maximum(height, .55*stones+cloud*4), height)
    save_colour("rubble", rgb)
    save_normal("rubble", height, .42)


# Quarters of the metal sheet: zinc, white paint, dark paint, rust
ZINC, PAINT, DARK, RUST = (0, .5), (.5, .5), (0, 0), (.5, 0)


def metal_sheet(rng):
    half = 128
    rgb, rough = np.zeros((256, 256, 3)), np.zeros((256, 256))
    for (u, v), base, shine in ((ZINC, (126, 130, 132), .46), (PAINT, (178, 177, 170), .45), (DARK, (74, 82, 86), .5),
                                (RUST, (104, 60, 38), .9)):
        y0, x0 = (0 if v else half), int(u*256)
        cloud = layered(rng, half, half, ((4, 4, .6), (11, 11, .4)))
        grain = layered(rng, half, half, ((64, 64, 1),))
        scratches = np.zeros((half, half))
        for _ in range(26):
            x, y, a = rng.uniform(0, half), rng.uniform(0, half), rng.normal(.2, .5)
            for s in np.arange(0, rng.uniform(8, 60), .5):
                scratches[int(y+s*np.sin(a)) % half, int(x+s*np.cos(a)) % half] = 1
        rust = step(value_noise(rng, half, half, 5, 5)*.6+value_noise(rng, half, half, 19, 19)*.4, .70, .84)
        if (u, v) == RUST:
            colour, r = tone(base, .5*cloud, .35*grain), np.full((half, half), shine)
        else:
            colour = tone(base, .12*cloud, .06*grain)
            colour = blend(colour, (168, 168, 164), .5*scratches)
            colour = blend(colour, (98, 66, 48), .75*rust)
            r = shine+.10*cloud+.4*rust-.1*scratches
        rgb[y0:y0+half, x0:x0+half], rough[y0:y0+half, x0:x0+half] = colour, r
    save_colour("metal", rgb)
    Image.fromarray(np.uint8(np.clip(np.round(rough*64)*4, 0, 255))).save(ART / "metal.data.png", optimize=True)


def leaf_sheet(rng):
    """Two broad leaves on the left, two fans of needles on the right."""
    half = 64
    rgb = np.zeros((128, 128, 3))
    y, x = np.mgrid[-1:1:64j, -1:1:64j]
    for i, base in enumerate(((78, 98, 40), (98, 106, 46))):
        veins = np.abs(np.sin((x*4+np.abs(y)*3)*np.pi))
        cloud = layered(rng, half, half, ((4, 4, .5), (12, 12, .4)))
        rgb[i*half:(i+1)*half, :half] = tone(base, .25*cloud, -.20*np.exp(-(y/.06)**2)*-1, .10*veins-.05)
    for i, base in enumerate(((46, 66, 38), (60, 76, 42))):
        needles = np.abs(np.sin((x*7-np.abs(y)*5)*np.pi))
        rgb[i*half:(i+1)*half, half:] = tone(base, .75*(needles-.55), .2*layered(rng, half, half, ((30, 30, 1),)))
    save_colour("foliage", rgb)


# ---------------------------------------------------------------- meshes

def unit(v):
    return v/max(np.linalg.norm(v), 1e-9)


def turn(yaw=0, pitch=0, roll=0):
    cy, sy, cp, sp, cr, sr = np.cos(yaw), np.sin(yaw), np.cos(pitch), np.sin(pitch), np.cos(roll), np.sin(roll)
    return np.array([[cy, -sy, 0], [sy, cy, 0], [0, 0, 1]]) @ np.array([[cp, 0, sp], [0, 1, 0], [-sp, 0, cp]]) \
        @ np.array([[1, 0, 0], [0, cr, -sr], [0, sr, cr]])


class Mesh:
    def __init__(self):
        self.faces = []                                 # (material, corners, texture coordinates, normals or None)

    def polygon(self, material, corners, uv, normals=None):
        """A flat convex polygon, counter-clockwise from outside."""
        for i in range(1, len(corners)-1):
            pick = (0, i, i+1)
            self.faces.append((material, [np.asarray(corners[k], float) for k in pick], [uv[k] for k in pick],
                               [normals[k] for k in pick] if normals else None))

    def add(self, other, matrix=np.eye(3), offset=(0, 0, 0), size=1.0, keep=None):
        for material, corners, uv, normals in other.faces:
            moved = [matrix @ (c*size)+offset for c in corners]
            if keep and not keep(moved):
                continue
            self.faces.append((material, moved, uv, [matrix @ n for n in normals] if normals else None))
        return self

    def write(self, stem):
        assert not stem[-1].isdigit()
        index, lines, triangles = {}, {"pos": [], "norm": [], "uv": []}, {}
        for material, corners, uv, normals in self.faces:
            flat = np.cross(corners[1]-corners[0], corners[2]-corners[0])
            if np.linalg.norm(flat) < 1e-9:
                continue
            flat = unit(flat)
            for k in range(3):
                n = normals[k] if normals else flat
                key = (tuple(np.round(corners[k], 3)), tuple(np.round(n, 2)), tuple(np.round(uv[k], 3)))
                if key not in index:
                    index[key] = len(index)
                    for name, values in zip(lines, key):
                        lines[name].append(values)
                triangles.setdefault(material, []).append(index[key])

        def source(name, axes):
            text = " ".join(f"{v:.3f}".rstrip("0").rstrip(".") if abs(v) >= .0005 else "0" for p in lines[name] for v in p)
            n = len(lines[name])
            params = "".join(f'<param name="{a}" type="float"/>' for a in axes)
            return (f'<source id="{name}"><float_array id="{name}A" count="{n*len(axes)}">{text}</float_array><technique_common>'
                    f'<accessor source="#{name}A" count="{n}" stride="{len(axes)}">{params}</accessor></technique_common></source>')
        faces = "".join(f'<triangles count="{len(i)//3}" material="{m}"><input semantic="VERTEX" source="#v" offset="0"/>'
                        '<input semantic="NORMAL" source="#norm" offset="0"/><input semantic="TEXCOORD" source="#uv" offset="0"/>'
                        f'<p>{" ".join(map(str, i))}</p></triangles>\n' for m, i in triangles.items())
        materials = "".join(f'<material id="{m}" name="{m}"><instance_effect url="#surface"/></material>' for m in triangles)
        binds = "".join(f'<instance_material symbol="{m}" target="#{m}"/>' for m in triangles)
        (ART / f"{stem}.dae").write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit meter="1" name="meter"/><up_axis>Z_UP</up_axis></asset>
<library_effects><effect id="surface"><profile_COMMON><technique sid="common"><lambert><diffuse><color>0.45 0.42 0.38 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials>{materials}</library_materials>
<library_geometries><geometry id="piece" name="{stem}"><mesh>
{source("pos", "XYZ")}
{source("norm", "XYZ")}
{source("uv", "ST")}
<vertices id="v"><input semantic="POSITION" source="#pos"/></vertices>
{faces}</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="Scene"><node id="{stem}" name="{stem}"><instance_geometry url="#piece"><bind_material><technique_common>{binds}</technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#Scene"/></scene>
</COLLADA>
''', encoding="utf-8", newline="\n")
        points = np.array(lines["pos"])
        return sum(len(i) for i in triangles.values())//3, points.min(0), points.max(0)


def wood_uv(row, along, across, shift=0.0):
    """along in metres, across 0-1 over the width of the board. Row 0 is the top of the image."""
    return (along*.55+shift, 1-(row+.07+.86*np.clip(across, 0, 1))/8)


def plank(rng, row, length=1.0, width=.12, thick=.026, jag=(.10, .10), lanes=4, bend=0.0):
    """A board torn off at its ends. A jag of 0 is a sawn end."""
    mesh, shift = Mesh(), rng.uniform(0, 1)
    y = np.linspace(-.5, .5, lanes+1)*width
    y[1:-1] += rng.uniform(-.2, .2, lanes-1)*width/lanes
    ends = []
    for side, depth in zip((-1, 1), jag):
        teeth = np.array([(i % 2)*.75+rng.uniform(0, .5) for i in range(lanes+1)])
        ends.append(side*(length/2-depth*teeth))

    def lift(x):
        return bend*(1-(2*x/length)**2)

    def at(x, yy, top):
        return np.array([x, yy, lift(x)+(thick/2 if top else -thick/2)])
    # The outer fibres run on a little further on the lower side, so the end is not a clean cut.
    under = [e*rng.uniform(.93, 1, lanes+1) if d else e for e, d in zip(ends, jag)]
    cuts = (0,) if bend else ()
    for i in range(lanes):
        for top in (True, False):
            left, right = (ends if top else under)
            xs = [(left[i], left[i+1])]+[(c, c) for c in cuts]+[(right[i], right[i+1])]
            for (a0, a1), (b0, b1) in zip(xs, xs[1:]):
                quad = [at(a0, y[i], top), at(b0, y[i], top), at(b1, y[i+1], top), at(a1, y[i+1], top)]
                uv = [wood_uv(row, p[0], p[1]/width+.5, shift) for p in quad]
                mesh.polygon("dwWood", quad if top else quad[::-1], uv if top else uv[::-1])
        for e, side in ((0, -1), (1, 1)):
            quad = [at(under[e][i], y[i], False), at(under[e][i+1], y[i+1], False), at(ends[e][i+1], y[i+1], True), at(ends[e][i], y[i], True)]
            uv = [wood_uv(FRESH, .03*k+i*.02, .3+.1*k, shift) for k in range(4)]
            mesh.polygon("dwWood", quad if side > 0 else quad[::-1], uv)
    for i, side in ((0, -1), (lanes, 1)):
        quad = [at(under[0][i], y[i], False), at(under[1][i], y[i], False), at(ends[1][i], y[i], True), at(ends[0][i], y[i], True)]
        uv = [wood_uv(row, p[0], .1 if k < 2 else .32, shift+.3) for k, p in enumerate(quad)]
        mesh.polygon("dwWood", quad if side < 0 else quad[::-1], uv if side < 0 else uv[::-1])
    return mesh


def splinter(rng, row, length=.38, width=.034):
    """A sliver: a crooked spindle of four sides with one weathered face."""
    mesh, stations = Mesh(), np.array([-.5, -.22, .1, .5])*length
    girth = np.array([.12, 1, .75, .03])*rng.uniform(.85, 1.15, 4)
    drift = np.array([0, rng.normal(0, .006), rng.normal(0, .010), 0])
    ring = [np.array([(x, d+s*width/2*g, t*width*.22*g) for s, t in ((-1, -1), (1, -.8), (.8, 1), (-.9, .8))])
            for x, g, d in zip(stations, girth, drift)]
    for a, b in zip(ring, ring[1:]):
        for k in range(4):
            j = (k+1) % 4
            quad = [a[k], a[j], b[j], b[k]]
            face = row if k == 2 else FRESH
            mesh.polygon("dwWood", quad[::-1], [wood_uv(face, p[0], .2+.15*k+(.3 if n in (1, 2) else 0)) for n, p in enumerate(quad)][::-1])
    mesh.polygon("dwWood", ring[0], [wood_uv(FRESH, .1*k, .5) for k in range(4)])
    return mesh


def quarter(cell, point, normal, scale, shift):
    """Planar texture coordinates inside one quarter of a sheet, along the main axis of the face."""
    axis = int(np.argmax(np.abs(normal)))
    a, b = [point[k] for k in range(3) if k != axis]
    def place(t, start):
        return .02+.46*np.clip(.5+t*scale+start, 0, 1)
    return (cell[0]+place(a, shift[0]), cell[1]+place(b, shift[1]))


def block(rng, size, cuts, depth, faces=CAST, inside=BROKEN, scale=1.7):
    """A box with corners and edges knocked off by planes. Cut faces show the inside of the material."""
    half = np.asarray(size, float)/2
    solid = []
    for axis in range(3):
        for sign in (-1, 1):
            n = np.zeros(3)
            n[axis] = sign
            u, v = np.roll(np.eye(3)[axis], 1), np.roll(np.eye(3)[axis], 2)
            corners = [half*(n+a*u+b*v) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))][::sign]
            solid.append((faces, corners))
    for i in range(cuts):
        n = unit(rng.normal(0, 1, 3)*np.array([1, 1, .55]))
        reach = np.abs(n*half).sum()
        solid = clip(solid, n, reach*(1-rng.uniform(*depth)), inside)
    # Stay inside one quarter of the sheet, at a different spot for each block.
    scale = min(scale, 1/max(size))
    mesh, shift = Mesh(), rng.uniform(-.5, .5, 2)*(1-scale*max(size))
    for cell, corners in solid:
        n = unit(np.cross(corners[1]-corners[0], corners[2]-corners[0]))
        mesh.polygon("dwMasonry", corners, [quarter(cell, c, n, scale, shift) for c in corners])
    return mesh


def clip(solid, normal, distance, cell):
    """Cut a convex solid with a plane and close it with a new face."""
    out, rim = [], []
    for kind, corners in solid:
        side = [float(normal @ c)-distance for c in corners]
        kept = []
        for i, c in enumerate(corners):
            j = (i+1) % len(corners)
            if side[i] <= 0:
                kept.append(c)
            if (side[i] < 0 < side[j]) or (side[j] < 0 < side[i]):
                p = c+(corners[j]-c)*side[i]/(side[i]-side[j])
                kept.append(p)
                rim.append(p)
        if len(kept) >= 3:
            out.append((kind, kept))
    unique = []
    for p in rim:
        if all(np.linalg.norm(p-q) > 1e-6 for q in unique):
            unique.append(p)
    if len(unique) >= 3:
        centre = np.mean(unique, 0)
        u = unit(unique[0]-centre)
        v = np.cross(normal, u)
        unique.sort(key=lambda p: np.arctan2((p-centre) @ v, (p-centre) @ u))
        out.append((cell, unique))
    return out


def brick(rng, broken=False):
    """21 x 10 x 6.5 cm. Each one takes its own part of the brick sheet."""
    length = .21*(rng.uniform(.45, .7) if broken else 1)
    half = np.array([length, .10, .065])/2
    solid = []
    for axis in range(3):
        for sign in (-1, 1):
            n = np.zeros(3)
            n[axis] = sign
            u, v = np.roll(np.eye(3)[axis], 1), np.roll(np.eye(3)[axis], 2)
            solid.append(("face", [half*(n+a*u+b*v) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))][::sign]))
    if broken:
        solid = clip(solid, unit(np.array([1, rng.uniform(-.5, .5), rng.uniform(-.5, .5)])), half[0]*rng.uniform(.6, .85), "cut")
    else:
        solid = clip(solid, unit(rng.choice((-1, 1), 3)*np.array([.6, 1, 1])), np.abs(half*np.array([.39, .65, .65])).sum()*.97, "cut")
    col, row = rng.integers(2), rng.integers(8)
    mesh = Mesh()
    for kind, corners in solid:
        uv = [(.25*col+.01+.23*(c[0]/.21+.5), .5-(row+.12+.76*np.clip((c[2]/.065 if abs(np.cross(corners[1]-corners[0], corners[2]-corners[0])[1]) > 1e-9
              and k is not None else c[1]/.10)+.5, 0, 1))/16) for k, c in enumerate(corners)]
        mesh.polygon("dwMasonry", corners, uv)
    return mesh


def brick_clump(rng, courses, across):
    """Bricks still held together by their mortar."""
    mesh, pitch, rise = Mesh(), .22, .075
    height = courses*rise
    for c in range(courses):
        for i in range(across):
            if rng.random() < .16 and (c in (0, courses-1) or i in (0, across-1)):
                continue
            x = (i-(across-1)/2+(c % 2)*.5-.25)*pitch
            z = c*rise+rise/2-height/2
            mesh.add(brick(rng, broken=rng.random() < .25), turn(rng.normal(0, .02)), (x, rng.normal(0, .002), z))
    bed = block(rng, ((across-.25)*pitch, .086, height*.97), 3, (.12, .3), MORTAR, MORTAR, 2)
    mesh.add(bed)
    # Lay the wall on its face: the thin side has to be along z.
    lying = Mesh()
    return lying.add(mesh, turn(0, 0, np.pi/2))


def tube(material, path, radius, uv_cell, sides=5, taper=1.0):
    """A smooth bar along a path."""
    mesh, path = Mesh(), [np.asarray(p, float) for p in path]
    rings = []
    for i, p in enumerate(path):
        along = unit(path[min(i+1, len(path)-1)]-path[max(i-1, 0)])
        side = unit(np.cross(along, (.12, .2, 1) if abs(along[2]) < .9 else (1, 0, 0)))
        up = np.cross(side, along)
        r = radius*(1+(taper-1)*i/(len(path)-1))
        dirs = [np.cos(a)*side+np.sin(a)*up for a in np.arange(sides+1)*2*np.pi/sides]
        rings.append(([p+r*d for d in dirs], dirs))
    for i, ((a, na), (b, nb)) in enumerate(zip(rings, rings[1:])):
        for k in range(sides):
            quad, normals = [a[k], a[k+1], b[k+1], b[k]], [na[k], na[k+1], nb[k+1], nb[k]]
            uv = [uv_cell(i/(len(path)-1), k/sides), uv_cell(i/(len(path)-1), (k+1)/sides),
                  uv_cell((i+1)/(len(path)-1), (k+1)/sides), uv_cell((i+1)/(len(path)-1), k/sides)]
            if np.cross(quad[1]-quad[0], quad[2]-quad[0]) @ normals[0] < 0:
                quad, normals, uv = quad[::-1], normals[::-1], uv[::-1]
            mesh.polygon(material, quad, uv, normals)
    return mesh


def rust_uv(u, v):
    return (.52+.44*u, .04+.42*v)


def bark_uv(u, v):
    return wood_uv(BARK, u*1.2, v)


def with_rebar(rng, size, bars, reach):
    """Broken concrete with its bent reinforcement showing."""
    mesh = block(rng, size, 7, (.10, .34))
    for i in range(bars):
        y = (i-(bars-1)/2)*size[1]*.55/max(1, bars-1)+rng.normal(0, .01)
        for side in ((-1, 1) if i != 1 else (1,)):
            x, z, bend = side*size[0]*.26, rng.normal(0, .01), rng.normal(0, 1, 2)*np.array([.10, .05])
            length = reach*rng.uniform(.7, 1.25)
            path = [(x, y, z), (side*size[0]*.5, y, z), (side*(size[0]*.5+length*.5), y+bend[0]*.35, z+bend[1]*.4),
                    (side*(size[0]*.5+length*.92), y+bend[0], z+bend[1])]
            mesh.add(tube("dwMetal", path, .007, rust_uv, 4))
    return mesh


def slab(rng, length=1.0, width=.66, thick=.09):
    """A flat piece of wall or floor with a ragged outline."""
    angles = np.arange(9)*2*np.pi/9+rng.uniform(-.22, .22, 9)
    edge = [np.array([np.cos(a), np.sin(a)])/max(abs(np.cos(a)), abs(np.sin(a)))*rng.uniform(.74, 1) for a in angles]
    top = [np.array([e[0]*length/2, e[1]*width/2, thick/2]) for e in edge]
    low = [np.array([e[0]*length/2*s, e[1]*width/2*s, -thick/2]) for e, s in zip(edge, rng.uniform(.86, 1.02, 9))]
    mesh, shift, up, scale = Mesh(), np.zeros(2), np.array([0, 0, 1]), 1/length
    mesh.polygon("dwMasonry", top, [quarter(CAST, p, up, scale, shift) for p in top])
    mesh.polygon("dwMasonry", low[::-1], [quarter(CAST, p, up, scale, shift) for p in low[::-1]])
    for i in range(9):
        j = (i+1) % 9
        quad = [low[i], low[j], top[j], top[i]]
        n = unit(np.cross(quad[1]-quad[0], quad[2]-quad[0]))
        mesh.polygon("dwMasonry", quad, [quarter(BROKEN, p, n, scale, shift) for p in quad])
    return mesh


def sheet(rng, length, width, cell, ribs=0, crumple=.05, columns=10, rows=4, torn=True):
    """Sheet metal: ribbed or plain, bent across its length, with a torn edge."""
    bend, twist, phase = rng.uniform(.5, 1.1)*rng.choice((-1, 1)), rng.uniform(-.5, .5), rng.uniform(0, 6, 4)
    xs, ys = np.linspace(-.5, .5, columns+1), np.linspace(-.5, .5, rows+1)

    def point(i, j):
        x, y = xs[i], ys[j]
        x += (.05*rng.uniform(-1, 1) if torn and i in (0, columns) else 0)
        # Creased rather than curved: a kink at a third of the length and one near the end.
        z = bend*crumple*2.2*max(0, x-.05)+crumple*1.4*max(0, -.28-x)
        z += crumple*(.35*np.sin(5*x+phase[0]+2*y)+.25*np.sin(9*y+phase[1]))+twist*x*y*crumple*3
        if ribs:
            z += .013*(1 if j % 2 else -1)
        return np.array([x*length, y*width, z*length])
    grid = [[point(i, j) for j in range(rows+1)] for i in range(columns+1)]
    middle = np.mean([p[2] for col in grid for p in col])
    for col in grid:
        for p in col:
            p[2] -= middle
    mesh = Mesh()
    def uv(i, j):
        return (cell[0]+.02+.46*i/columns, cell[1]+.02+.46*j/rows)
    for i in range(columns):
        for j in range(rows):
            corners, tex = [grid[i][j], grid[i+1][j], grid[i+1][j+1], grid[i][j+1]], [uv(i, j), uv(i+1, j), uv(i+1, j+1), uv(i, j+1)]
            mesh.polygon("dwMetal", [corners[0], corners[1], corners[2]], tex[:3])
            mesh.polygon("dwMetal", [corners[0], corners[2], corners[3]], [tex[0], tex[2], tex[3]])
    return mesh


def rail_strip(rng, length=1.1):
    """A short, twisted length of guardrail with its double wave."""
    profile = [(-.155, 0), (-.105, .055), (-.055, .055), (0, 0), (.055, .055), (.105, .055), (.155, 0)]
    mesh, columns = Mesh(), 6
    def point(i, k):
        x = i/columns-.5
        flatten = 1-.75*abs(x*2)**3                     # crushed towards the torn ends
        y, z = profile[k]
        a, kink = .55*x, .24*max(0, x-.02)-.10*max(0, -.2-x)
        z *= flatten
        return np.array([x*length+(rng.uniform(-.03, .03) if i in (0, columns) else 0), y*np.cos(a)-z*np.sin(a), y*np.sin(a)+z*np.cos(a)+kink*length-.03])
    grid = [[point(i, k) for k in range(len(profile))] for i in range(columns+1)]
    for i in range(columns):
        for k in range(len(profile)-1):
            quad = [grid[i][k], grid[i+1][k], grid[i+1][k+1], grid[i][k+1]]
            uv = [(.02+.46*a/columns, .52+.46*b/6) for a, b in ((i, k), (i+1, k), (i+1, k+1), (i, k+1))]
            mesh.polygon("dwMetal", quad[:3], uv[:3])
            mesh.polygon("dwMetal", [quad[0], quad[2], quad[3]], [uv[0], uv[2], uv[3]])
    return mesh


def shard(rng, corners, size):
    angles = np.sort(rng.uniform(0, 2*np.pi, corners))
    while np.max(np.diff(np.append(angles, angles[0]+2*np.pi))) > 2.7:
        angles = np.sort(rng.uniform(0, 2*np.pi, corners))
    ring = [np.array([np.cos(a)*size, np.sin(a)*size*.55, 0])*rng.uniform(.65, 1) for a in angles]
    up = np.array([0, 0, .003])
    mesh = Mesh()
    mesh.polygon("dwGlass", [p+up for p in ring], [(.5+p[0], .5+p[1]) for p in ring])
    for i, p in enumerate(ring):
        q = ring[(i+1) % corners]
        mesh.polygon("dwGlassEdge", [p-up, q-up, q+up, p+up], [(0, 0), (1, 0), (1, 1), (0, 1)])
    return mesh


def leaf(rng, base, along, size, kind):
    """One folded leaf or a flat fan of needles: two triangles on each side of the midrib."""
    side = unit(np.cross(along, unit(rng.normal(0, 1, 3)+np.array([0, 0, 1.5]))))
    up = np.cross(side, along)
    width = size*(.34 if kind < 2 else .15)
    tip, mid = base+along*size, base+along*size*.45
    a, b = mid+side*width+up*width*.35, mid-side*width+up*width*.35
    u0, v0 = (.01 if kind < 2 else .51), (.51 if kind % 2 == 0 else .01)
    def tex(u, v):
        return (u0+.48*u, v0+.48*v)
    mesh = Mesh()
    mesh.polygon("dwFoliage", [base, a, tip], [tex(0, .5), tex(.45, 1), tex(1, .5)])
    mesh.polygon("dwFoliage", [base, tip, b], [tex(0, .5), tex(1, .5), tex(.45, 0)])
    return mesh


def branch(rng, conifer, twigs, leaves):
    """About 1 m long. Leaves are plain geometry, so nothing depends on transparency."""
    mesh = Mesh()
    path = [np.array([-.5, 0, 0]), np.array([-.15, rng.normal(0, .03), .02]), np.array([.2, rng.normal(0, .05), .03]), np.array([.5, rng.normal(0, .08), .0])]
    mesh.add(tube("dwWood", path, .022, bark_uv, 5, .25))
    mesh.polygon("dwWood", [path[0]+np.array([0, y, z])*.022 for y, z in ((1, 0), (.3, -.95), (-.8, -.6), (-.8, .6), (.3, .95))],
                 [wood_uv(FRESH, .02*k, .4+.05*k) for k in range(5)])
    spine = lambda t: path[int(min(2, t*3))]+(path[int(min(2, t*3))+1]-path[int(min(2, t*3))])*(t*3-int(min(2, t*3)))
    for i in range(twigs):
        t = .22+.72*i/twigs
        start, side = spine(t), (1 if i % 2 else -1)
        ahead = unit(np.array([.75, side*rng.uniform(.6, 1.1), rng.normal(0, .22)]))
        length = (.40 if conifer else .34)*(1.1-t)*rng.uniform(.8, 1.2)+.08
        end = start+ahead*length
        if not conifer:
            mesh.add(tube("dwWood", [start, end], .007, bark_uv, 3, .3))
        for k in range(leaves):
            s = (k+1)/leaves
            out = unit(ahead+np.array([.2, (1 if k % 2 else -1)*.75, rng.normal(0, .25)])*(.9 if s < 1 else .15))
            size = (rng.uniform(.18, .27) if conifer else rng.uniform(.11, .16))
            mesh.add(leaf(rng, start+(end-start)*s*.95, out, size, 2+int(rng.random() < .5) if conifer else int(rng.random() < .5)))
    if conifer:
        for k in range(5):
            mesh.add(leaf(rng, spine(.35+.16*k), unit(np.array([1, rng.normal(0, .3), .1])), .22, 2))
    else:
        mesh.add(leaf(rng, path[3], np.array([1., 0, 0]), .14, 0))
    return mesh


# ---------------------------------------------------------------- heaps

def heap(rng, half, height, chunks, cells):
    """A mound of dust and grit with recognisable pieces lying in it at their real size."""
    level = rng.uniform(.55, 1, (cells+1, cells+1))
    def surface(x, y):
        return height*.55*max(0, 1-max(abs(x), abs(y))**2.2)
    def point(i, j):
        x, y = 2*i/cells-1, 2*j/cells-1
        # Round the corners and ravel the edge, which dips below ground level.
        spread = (1-.24*x*x*y*y)*(.80+.22*level[i, j])
        return np.array([x*spread*half, y*spread*half, surface(x, y)*level[i, j]*1.15-.05])
    grid = [[point(i, j) for j in range(cells+1)] for i in range(cells+1)]
    def normal(i, j):
        a, b = grid[min(i+1, cells)][j]-grid[max(i-1, 0)][j], grid[i][min(j+1, cells)]-grid[i][max(j-1, 0)]
        return unit(np.cross(a, b))
    mesh = Mesh()
    for i in range(cells):
        for j in range(cells):
            pick = ((i, j), (i+1, j), (i+1, j+1), (i, j+1))
            corners, normals = [grid[a][b] for a, b in pick], [normal(a, b) for a, b in pick]
            uv = [(c[0]/2.5, c[1]/2.5) for c in corners]
            for k in ((0, 1, 2), (0, 2, 3)):
                mesh.polygon("dwRubble", [corners[n] for n in k], [uv[n] for n in k], [normals[n] for n in k])
    for make, count, tilt, bed in chunks:
        for _ in range(count):
            x, y = np.clip(rng.normal(0, .52, 2), -.92, .92)
            z = surface(x, y)*.92+bed
            m = turn(rng.uniform(0, 2*np.pi), rng.normal(0, tilt), rng.normal(0, tilt))
            # Leave out what the mound or the ground hides anyway.
            mesh.add(make(), m, np.array([x*half*.93, y*half*.93, z]),
                     keep=lambda c: any(p[2] > max(0, .75*surface(p[0]/half, p[1]/half))+.01 for p in c))
    return mesh


def pieces():
    rng = np.random.default_rng(5521)
    made = {}

    def out(stem, mesh):
        triangles, lo, hi = mesh.write(stem)
        made[stem] = (triangles, lo, hi)
    out("plankPine", plank(rng, PINE, jag=(0, .13)))
    out("plankGrey", plank(rng, GREY, jag=(.09, .16), bend=.02))
    out("plankDark", plank(rng, STAIN, jag=(.12, .05)))
    out("plankWhite", plank(rng, WHITE, jag=(0, .15)))
    out("plankRed", plank(rng, RED, jag=(.08, .13)))
    out("splinterA", splinter(rng, PINE))
    out("splinterB", splinter(rng, GREY, .30, .045))
    out("splinterC", splinter(rng, BROWN, .46, .030))
    out("concreteA", block(rng, (.42, .32, .24), 6, (.10, .36)))
    out("concreteB", block(rng, (.46, .26, .20), 7, (.12, .38)))
    out("concreteC", block(rng, (.34, .32, .16), 5, (.10, .34)))
    out("rebarA", with_rebar(rng, (.52, .36, .20), 3, .30))
    out("rebarB", with_rebar(rng, (.44, .30, .17), 2, .42))
    out("slabA", slab(rng))
    out("slabB", slab(rng, .85, .72, .08))
    out("brickA", brick(rng))
    out("brickB", brick(rng, True))
    out("brickC", brick(rng))
    out("clumpA", brick_clump(rng, 3, 2))
    out("clumpB", brick_clump(rng, 4, 3))
    out("sheetA", sheet(rng, 1, .62, ZINC, ribs=1, columns=8, rows=10))
    out("sheetB", sheet(rng, .8, .55, PAINT, crumple=.075))
    out("sheetC", sheet(rng, .7, .4, DARK, crumple=.09, columns=8, rows=3))
    out("rail", rail_strip(rng))
    out("glassA", shard(rng, 3, .11))
    out("glassB", shard(rng, 4, .13))
    out("glassC", shard(rng, 5, .10))
    out("glassD", shard(rng, 3, .16))
    out("branchLeafy", branch(rng, False, 7, 5))
    out("branchTwig", branch(rng, False, 4, 4))
    out("branchFir", branch(rng, True, 12, 5))

    def rough(low, high, flat=1.0, cuts=2):
        return lambda: block(rng, rng.uniform(low, high, 3)*np.array([1.2, 1, flat]), cuts, (.12, .34))

    def board(low, high):
        return lambda: plank(rng, int(rng.choice((PINE, GREY, STAIN, BROWN))), rng.uniform(low, high), rng.uniform(.10, .19), .035, (.1, .14), lanes=2)

    def beam(low, high):
        return lambda: plank(rng, int(rng.choice((PINE, BROWN))), rng.uniform(low, high), .13, .11, (.05, .12), lanes=2)
    whole, half_brick, clump = lambda: brick(rng), lambda: brick(rng, True), lambda: brick_clump(rng, 2, 2)
    iron, cover = lambda: with_rebar(rng, (.5, .34, .16), 2, .5), lambda: slab(rng, rng.uniform(.8, 1.4), rng.uniform(.6, .9), .09)
    tin = lambda: sheet(rng, rng.uniform(1.0, 1.6), .8, ZINC, ribs=1, crumple=.035, columns=4, rows=6)
    out("rubbleHeapSmall", heap(rng, 1.5, .5, ((rough(.14, .38), 20, .5, .06), (cover, 3, .22, .10), (half_brick, 8, .5, .04), (iron, 2, .2, .10), (board(.6, 1.2), 3, .12, .10)), 7))
    out("rubbleHeap", heap(rng, 4.5, 1.0, ((rough(.2, .65), 42, .5, .08), (cover, 13, .22, .16), (clump, 7, .5, .10), (iron, 4, .25, .18), (board(1.2, 2.6), 11, .13, .16), (beam(1.6, 3.0), 5, .13, .18)), 11))
    out("brickHeapSmall", heap(rng, 1.5, .5, ((whole, 30, .6, .05), (half_brick, 16, .6, .04), (clump, 6, .5, .08)), 7))
    out("brickHeap", heap(rng, 4.5, 1.0, ((whole, 56, .6, .04), (half_brick, 26, .6, .04), (clump, 12, .5, .07), (cover, 5, .22, .14), (board(1.2, 2.6), 9, .13, .16), (beam(1.6, 3.0), 5, .13, .18)), 11))
    out("lumberHeapSmall", heap(rng, 1.5, .5, ((board(.7, 1.9), 26, .16, .09), (beam(.8, 1.6), 5, .16, .10), (tin, 2, .16, .16)), 6))
    out("lumberHeap", heap(rng, 4.5, 1.0, ((board(1.2, 3.0), 46, .15, .16), (beam(1.8, 3.4), 10, .15, .20), (tin, 5, .15, .24)), 9))
    return made


def materials():
    art, stock = "/art/destructibleWorld/", {}

    def add(name, stage, **extra):
        stock[name] = {"name": name, "mapTo": name, "class": "Material", "version": 1.5, "Stages": [stage], **extra}
    add("dwFractureBark", {"baseColorMap": art+"tree_bark.color.png", "roughnessFactor": .96})
    add("dwFractureWood", {"baseColorMap": art+"tree_endgrain.color.png", "roughnessFactor": .87})
    for name, sheet_name, rough in (("dwWood", "wood", .86), ("dwMasonry", "masonry", .94), ("dwRubble", "rubble", .97)):
        add(name, {"baseColorMap": f"{art}{sheet_name}.color.png", "normalMap": f"{art}{sheet_name}.normal.png", "roughnessFactor": rough})
    add("dwMetal", {"baseColorMap": art+"metal.color.png", "roughnessMap": art+"metal.data.png", "roughnessFactor": 1, "metallicFactor": .35}, doubleSided=True)
    add("dwFoliage", {"baseColorMap": art+"foliage.color.png", "roughnessFactor": .8}, doubleSided=True)
    add("dwGlass", {"baseColorFactor": [.50, .66, .66, .42], "roughnessFactor": .06}, translucent=True, translucentBlendOp="Lerp", doubleSided=True)
    add("dwGlassEdge", {"baseColorFactor": [.30, .52, .46, 1], "roughnessFactor": .15}, doubleSided=True)
    (ART / "main.materials.json").write_text(json.dumps(stock, indent=2)+"\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    seeds = np.random.default_rng(3301)
    wood_sheet(seeds)
    masonry_sheet(seeds)
    rubble_sheet(seeds)
    metal_sheet(seeds)
    leaf_sheet(seeds)
    materials()
    for stem, (triangles, lo, hi) in pieces().items():
        print(f"{stem:16} {triangles:5} triangles  {np.round(lo, 3)} {np.round(hi, 3)}")
