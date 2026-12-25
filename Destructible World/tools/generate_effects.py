"""Build the original break sounds, particle sprites, particle datablocks and rubble meshes."""
import json
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image

ART = Path(__file__).resolve().parents[1] / "mod/art/destructibleWorld"
RATE = 32000


# ---------------------------------------------------------------- sounds

def noise(rng, seconds, low, high, tilt=0):
    """Band-limited noise. tilt < 0 makes it darker towards the top of the band."""
    n = int(seconds*RATE)
    f = np.fft.rfftfreq(n, 1/RATE)
    band = 1/np.sqrt((1+(low/np.maximum(f, 1))**6)*(1+(f/high)**6))
    band *= (np.maximum(f, 20)/1000)**tilt
    x = np.fft.irfft(np.fft.rfft(rng.normal(size=n))*band, n)
    return x/np.std(x)


def ring(seconds, modes):
    """Sum of decaying partials: (frequency, decay time, level)."""
    t = np.arange(int(seconds*RATE))/RATE
    x = sum(level*np.sin(2*np.pi*f*t+f)*np.exp(-t/decay) for f, decay, level in modes)
    return x*np.minimum(1, (seconds-t)/.04)


def decay(seconds, attack, fall):
    t = np.arange(int(seconds*RATE))/RATE
    return np.minimum(1, t/attack)*np.exp(-t/fall)


def mix(length, parts):
    out = np.zeros(int(length*RATE))
    for at, x in parts:
        i = int(at*RATE)
        x = x[:max(0, out.size-i)]
        out[i:i+x.size] += x
    return out


def snap(rng, pitch, level=1.0):
    """Wood fibre letting go: a click that excites a short, dull body."""
    s = .16
    modes = [(pitch*m*rng.uniform(.96, 1.04), rng.uniform(.010, .030)/m**.4, 1/m) for m in (1, 1.62, 2.41, 3.3)]
    return level*(.8*ring(s, modes)+.9*noise(rng, s, pitch*1.5, 7000, -.4)*decay(s, .0004, .006)
                  + .35*noise(rng, s, 200, 2600)*decay(s, .001, .030))


def crackle(rng, seconds, count, low, high, level):
    parts = []
    for at in np.sort(rng.uniform(0, 1, count)**1.7)*seconds:
        parts.append((at, snap(rng, rng.uniform(low, high), level*rng.uniform(.25, 1)*(1-.7*at/seconds))))
    return mix(seconds+.2, parts)


def wood(rng):
    return mix(.85, [(0, snap(rng, 310, 1.2)), (.021, snap(rng, 460, .9)), (.055, snap(rng, 380, .7)),
                     (.03, crackle(rng, .5, 16, 420, 1300, .55)),
                     (0, .9*ring(.3, [(118, .05, 1), (187, .04, .6)]))])


def timber(rng):
    body = [(74, .13, 1), (121, .10, .8), (203, .07, .6), (338, .045, .4)]
    rustle = noise(rng, 1.7, 1800, 8500, -.3)*decay(1.7, .25, .5)*(1+.5*noise(rng, 1.7, 3, 11))
    return mix(1.9, [(0, 1.5*ring(.7, body)), (0, snap(rng, 210, 1.7)), (.034, snap(rng, 290, 1.4)),
                     (.09, snap(rng, 180, 1.3)), (.13, ring(.5, body)*.7),
                     (.05, crackle(rng, 1.0, 34, 260, 1100, .8)), (.10, .16*rustle)])


def metal(rng):
    base = rng.uniform(370, 460)
    modes = [(base*m*rng.uniform(.985, 1.015), d, a) for m, d, a in
             ((1, .16, .8), (1.51, .24, 1), (2.23, .20, .9), (2.92, .28, .9), (4.17, .17, .7), (5.6, .15, .6),
              (7.3, .10, .5), (9.9, .07, .35))]
    late = [(f*rng.uniform(.99, 1.01), d*.6, a) for f, d, a in modes]
    return mix(1.1, [(0, ring(1.0, modes)*np.minimum(1, np.arange(int(RATE))/RATE/.0008)),
                     (0, 1.1*noise(rng, .2, 300, 6000, -.5)*decay(.2, .0005, .018)),
                     (0, 1.1*ring(.3, [(92, .05, 1)])),
                     (rng.uniform(.12, .17), .45*ring(.7, late)), (rng.uniform(.29, .36), .2*ring(.6, late))])


def glass(rng):
    parts = [(0, 1.5*noise(rng, .3, 2400, 12000)*decay(.3, .0004, .022)),
             (.004, .7*noise(rng, .5, 3500, 13000)*decay(.5, .002, .10))]
    for at in np.sort(rng.exponential(.20, 46)):
        f = rng.uniform(2300, 8800)
        s = rng.uniform(.5, 1)*np.exp(-at/.42)
        parts.append((at, s*ring(.28, [(f, rng.uniform(.012, .05), .8), (f*1.73, .016, .4)])))
    return mix(1.25, parts)


def masonry(rng):
    parts = [(0, 1.5*noise(rng, .5, 70, 900, -.5)*decay(.5, .001, .060)), (0, 1.2*ring(.4, [(63, .07, 1), (104, .05, .7)])),
             (0, .8*noise(rng, .2, 900, 5200)*decay(.2, .0005, .014))]
    for at in np.sort(rng.exponential(.19, 40)):
        size = rng.uniform(.3, 1)
        parts.append((at+.02, .8*size*np.exp(-at/.4)*noise(rng, .09, 350/size**.5, 3600)*decay(.09, .0006, .010)))
    return mix(1.1, parts)


def foliage(rng):
    s = .9
    swish = noise(rng, s, 1500, 7800, -.35)*decay(s, .03, .20)*(1+.6*noise(rng, s, 5, 24))
    return mix(s+.1, [(0, swish), (.01, crackle(rng, .4, 18, 900, 2600, .5)), (0, .7*ring(.2, [(130, .03, 1)]))])


def thump(rng):
    return mix(.5, [(0, 1.3*ring(.4, [(112, .05, 1), (176, .035, .7), (298, .02, .4)])),
                    (0, .7*noise(rng, .3, 250, 2400, -.4)*decay(.3, .001, .025)),
                    (.09, .4*noise(rng, .3, 300, 2000)*decay(.3, .002, .03))])


def thud(rng):
    s = 1.1
    t = np.arange(int(s*RATE))/RATE
    drop = np.sin(2*np.pi*(47*t+3.2*(1-np.exp(-t/.05))))*np.exp(-t/.16)
    return mix(s+.2, [(0, 1.6*drop), (0, .9*noise(rng, .8, 45, 420, -.4)*decay(.8, .003, .10)),
                      (.004, .35*noise(rng, .9, 700, 5000, -.4)*decay(.9, .004, .13)),
                      (.05, crackle(rng, .5, 9, 300, 900, .35))])


def collapse(rng):
    s = 3.4
    t = np.arange(int(s*RATE))/RATE
    swell = np.minimum(1, t/.25)*np.exp(-np.maximum(0, t-1.0)/.62)
    rumble = noise(rng, s, 38, 330, -.55)*swell*(1+.35*noise(rng, s, 2, 9))
    grit = noise(rng, s, 700, 6000, -.5)*swell*(1+.5*noise(rng, s, 4, 17))
    parts = [(0, snap(rng, 170, 1.8)), (0, 1.1*rumble), (.05, .22*grit), (.02, crackle(rng, 1.7, 60, 170, 900, 1.0))]
    for at in (.33, .62, .95, 1.22):
        parts.append((at, rng.uniform(.6, 1)*masonry(rng)))
    return mix(s+.1, parts)


def write_sound(name, make, seed, loudness):
    """loudness: RMS of the loudest 80 ms, before the peak limiter."""
    x = make(np.random.default_rng(seed))
    x = np.fft.irfft(np.fft.rfft(x)*(lambda f: f**2/(f**2+30**2))(np.fft.rfftfreq(x.size, 1/RATE)), x.size)
    window = int(.08*RATE)
    rms = np.sqrt(np.convolve(x*x, np.ones(window)/window, "valid").max())
    x = .84*np.tanh(x*loudness/rms/.84)
    # Start and stop at silence so a source never clicks.
    fade = int(.03*RATE)
    x[-fade:] *= np.linspace(1, 0, fade)
    x[:16] *= np.linspace(0, 1, 16)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-",
                    "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-c:a", "libvorbis", "-q:a", "3",
                    str(ART / f"{name}.ogg")], input=x.astype("<f4").tobytes(), check=True)


def sounds():
    for name, make, seed, loudness in (
            ("wood_1", wood, 11, .26), ("wood_2", wood, 12, .26), ("timber_1", timber, 21, .33), ("timber_2", timber, 22, .33),
            ("metal_1", metal, 31, .24), ("metal_2", metal, 32, .24), ("glass_1", glass, 41, .22), ("glass_2", glass, 42, .22),
            ("masonry_1", masonry, 51, .28), ("masonry_2", masonry, 52, .28), ("foliage_1", foliage, 61, .17),
            ("thump_1", thump, 71, .24), ("thud_1", thud, 81, .34), ("collapse_1", collapse, 91, .32)):
        write_sound(name, make, seed, loudness)


# ---------------------------------------------------------------- particle sprites

def smooth_noise(rng, size, octaves):
    total = np.zeros((size, size))
    for cells, weight in octaves:
        grid = Image.fromarray(rng.random((cells, cells), dtype=np.float32))
        total += weight*np.asarray(grid.resize((size, size), Image.Resampling.BICUBIC))
    return total


def save_sprite(name, light, opacity):
    rgba = np.dstack([light, light, light, opacity])
    Image.fromarray(np.uint8(np.clip(rgba, 0, 1)*255)).save(ART / f"{name}.color.dds", pixel_format="DXT5")


def sprites():
    size = 128
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    rng = np.random.default_rng(6201)
    cloud = smooth_noise(rng, size, ((4, .42), (9, .28), (19, .18), (41, .12)))
    edge = np.clip(1-(x*x+y*y)*1.05, 0, 1)
    save_sprite("dust", .62+.42*(cloud-.5)-.10*y, np.clip(.12+.45*np.exp(-3*(x*x+y*y))+(cloud-.42)*1.6, 0, 1)*edge)

    size = 32
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    jag = .10*np.sin(x*9)+.06*np.sin(x*23+1)
    save_sprite("chip", .72+.35*y+.1*np.sin(x*31), np.clip((.24-np.abs(y+.25*x+jag)-.10*np.abs(x))*14, 0, 1)*(np.abs(x) < .9))
    leaf = .46*np.clip(1-(x/.88)**2, 0, 1)**.8
    save_sprite("leaf", .70-.30*np.exp(-(y/.05)**2)+.12*np.sin(x*17+np.abs(y)*9), np.clip((leaf-np.abs(y))*12, 0, 1))


def datablocks():
    blocks = {"dwEmitterNode": {"class": "ParticleEmitterNodeData", "timeMultiple": 1}}
    # name: sprite, sizes, colour, opacity, life ms, period ms, speed, spread, gravity, drag
    kinds = {
        "Dust": ("dust", (.5, 1.1, 1.7, 2.3), (.55, .50, .43), .34, 1500, 22, 1.7, 80, -.02, 1.4),
        "Cloud": ("dust", (1.8, 3.6, 5.2, 6.8), (.56, .52, .46), .42, 3200, 42, 3.4, 84, -.015, 1.1),
        "Splinter": ("chip", (.17, .17, .16, .14), (.52, .36, .20), 1, 1000, 9, 5.5, 75, 1, .3),
        "Grit": ("chip", (.12, .12, .11, .10), (.56, .53, .48), 1, 900, 9, 4.8, 75, 1, .3),
        "Glint": ("chip", (.09, .09, .08, .07), (.78, .90, .92), .85, 850, 7, 5.0, 80, 1, .2),
        "Leaf": ("leaf", (.17, .17, .16, .15), (.30, .37, .16), 1, 2300, 15, 3.6, 85, .16, 1.3),
    }
    for kind, (sprite, sizes, colour, opacity, life, period, speed, spread, gravity, drag) in kinds.items():
        image = f"art/destructibleWorld/{sprite}.color.dds"
        solid = opacity > .5
        blocks[f"dw{kind}Particle"] = {
            "class": "ParticleData", "textureName": image, "animTexName": image,
            "lifetimeMS": life, "lifetimeVarianceMS": int(life*.25),
            "times": [0, .7, .9, 1] if solid else [0, .12, .5, 1], "sizes": list(sizes),
            "colors": [[*colour, opacity], [*colour, opacity], [*colour, opacity*.7], [*colour, 0]] if solid
            else [[*colour, 0], [*colour, opacity], [*colour, round(opacity*.6, 3)], [*colour, 0]],
            "gravityCoefficient": gravity, "inheritedVelFactor": 0, "dragCoefficient": drag,
            "spinRandomMin": -240 if solid else -30, "spinRandomMax": 240 if solid else 30, "useInvAlpha": True}
        blocks[f"dw{kind}Emitter"] = {
            "class": "ParticleEmitterData", "particles": f"dw{kind}Particle", "ejectionPeriodMS": period,
            "periodVarianceMS": period//4, "ejectionVelocity": speed, "velocityVariance": round(speed*.45, 2),
            "thetaMin": 0, "thetaMax": spread, "blendStyle": "NORMAL", "softParticles": 0 if solid else 1}
    for name, block in blocks.items():
        block["name"] = name
    (ART / "effects.datablocks.json").write_text(json.dumps(blocks, indent=2)+"\n", encoding="utf-8", newline="\n")


# ---------------------------------------------------------------- rubble
# Both heaps cover x, y in [-1, 1] and rise to z = 1. The mod scales them to the footprint.

def box(rng, centre, size, yaw, pitch, roll):
    cy, sy, cp, sp, cr, sr = np.cos(yaw), np.sin(yaw), np.cos(pitch), np.sin(pitch), np.cos(roll), np.sin(roll)
    turn = np.array([[cy, -sy, 0], [sy, cy, 0], [0, 0, 1]]) @ np.array([[cp, 0, sp], [0, 1, 0], [-sp, 0, cp]]) \
        @ np.array([[1, 0, 0], [0, cr, -sr], [0, sr, cr]])
    quads = []
    for axis in range(3):
        for sign in (-1, 1):
            u, v = np.zeros(3), np.zeros(3)
            u[(axis+1) % 3], v[(axis+2) % 3] = 1, 1
            n = np.zeros(3)
            n[axis] = sign
            corners = [n+a*u+b*v for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))][::sign]
            wear = 1+rng.uniform(-.06, .06)
            quads.append([turn @ (c*size/2*wear)+centre for c in corners])
    return quads


def mound(rng, cells=9, height=.42):
    level = rng.uniform(.65, 1, (cells+1, cells+1))
    def point(i, j):
        x, y = 2*i/cells-1, 2*j/cells-1
        # Round the corners and ravel the edge, which dips below ground level.
        spread = (1-.24*x*x*y*y)*(.78+.24*level[i, j])
        return np.array([x*spread, y*spread, height*level[i, j]*max(0, 1-max(abs(x), abs(y))**2.4)-.06])
    return [[point(i, j), point(i+1, j), point(i+1, j+1), point(i, j+1)] for i in range(cells) for j in range(cells)]


def write_heap(stem, groups):
    lines = {"pos": [], "norm": []}
    triangles = {}
    for material, quads in groups.items():
        out = triangles.setdefault(material, [])
        for quad in quads:
            for a, b, c in ((0, 1, 2), (0, 2, 3)):
                p = [quad[a], quad[b], quad[c]]
                n = np.cross(p[1]-p[0], p[2]-p[0])
                n = n/max(np.linalg.norm(n), 1e-9)
                out.extend(range(len(lines["pos"]), len(lines["pos"])+3))
                lines["pos"].extend(p)
                lines["norm"].extend([n]*3)

    def source(name):
        values = lines[name]
        text = " ".join(f"{v:.3f}".rstrip("0").rstrip(".") if abs(v) >= .0005 else "0" for p in values for v in p)
        return (f'<source id="{name}"><float_array id="{name}A" count="{len(values)*3}">{text}</float_array><technique_common>'
                f'<accessor source="#{name}A" count="{len(values)}" stride="3"><param name="X" type="float"/>'
                f'<param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common></source>')
    faces = "".join(f'<triangles count="{len(i)//3}" material="{m}"><input semantic="VERTEX" source="#v" offset="0"/>'
                    f'<input semantic="NORMAL" source="#norm" offset="0"/><p>{" ".join(map(str, i))}</p></triangles>\n'
                    for m, i in triangles.items())
    materials = "".join(f'<material id="{m}" name="{m}"><instance_effect url="#surface"/></material>' for m in triangles)
    binds = "".join(f'<instance_material symbol="{m}" target="#{m}"/>' for m in triangles)
    (ART / f"{stem}.dae").write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit meter="1" name="meter"/><up_axis>Z_UP</up_axis></asset>
<library_effects><effect id="surface"><profile_COMMON><technique sid="common"><lambert><diffuse><color>0.45 0.42 0.38 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials>{materials}</library_materials>
<library_geometries><geometry id="heap" name="{stem}"><mesh>
{source("pos")}
{source("norm")}
<vertices id="v"><input semantic="POSITION" source="#pos"/></vertices>
{faces}</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="Scene"><node id="{stem}" name="{stem}"><instance_geometry url="#heap"><bind_material><technique_common>{binds}</technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#Scene"/></scene>
</COLLADA>
''', encoding="utf-8", newline="\n")


def heaps():
    rng = np.random.default_rng(7204)

    def scatter(count, size):
        quads = []
        for _ in range(count):
            x, y = np.clip(rng.normal(0, .42, 2), -.86, .86)
            z = .72*max(0, 1-max(abs(x), abs(y))**1.6)*rng.uniform(.35, 1)
            quads += box(rng, np.array([x, y, z]), size(), rng.uniform(0, 2*np.pi), rng.normal(0, .14), rng.normal(0, .12))
        return quads

    def slab():
        return np.array([rng.uniform(.10, .34), rng.uniform(.10, .26), rng.uniform(.10, .30)])

    def plank():
        return np.array([rng.uniform(.4, 1.0), rng.uniform(.035, .07), rng.uniform(.05, .10)])
    write_heap("rubblePile", {"dwRubbleDust": mound(rng), "dwRubble": scatter(34, slab), "dwMasonryChip": scatter(18, slab)})
    write_heap("lumberPile", {"dwRubbleDust": mound(rng, height=.26), "dwPlank": scatter(32, plank), "dwSplinter": scatter(20, plank)})


if __name__ == "__main__":
    sounds()
    sprites()
    datablocks()
    heaps()
