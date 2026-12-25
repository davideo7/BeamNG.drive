"""Build the original break sounds, particle sprites and particle datablocks."""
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
    """Four different puffs, chips and leaves on one sheet each, so that no two particles have to look alike."""
    size = 128
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    light, opacity = np.zeros((2*size, 2*size)), np.zeros((2*size, 2*size))
    for cell in range(4):
        rng = np.random.default_rng(6201+cell)
        cloud = smooth_noise(rng, size, ((3, .30), (6, .30), (13, .20), (27, .12), (55, .08)))
        # Bend the outline so that a puff is a cluster of billows and not a disc.
        lumps = smooth_noise(rng, size, ((4, .6), (9, .4)))-.5
        reach = np.hypot(x+.10*lumps, y)*(1+.75*lumps)
        body = np.clip(1.18-reach*1.25, 0, 1)**1.3
        edge = np.clip(1-np.maximum(abs(x), abs(y))**6, 0, 1)
        row, col = cell//2*size, cell % 2*size
        soft = smooth_noise(np.random.default_rng(6201+cell), size, ((3, .30), (6, .30), (13, .20)))
        slope = np.gradient(soft, axis=0)*size/2   # lit from above
        light[row:row+size, col:col+size] = .76+.40*(cloud-.5)-.16*y+.10*slope
        opacity[row:row+size, col:col+size] = np.clip(body*(.55+1.9*(cloud-.36)), 0, 1)*edge
    save_sprite("dust", light, opacity)

    size = 32
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    light, opacity = np.zeros((64, 64)), np.zeros((64, 64))
    for cell in range(4):
        rng = np.random.default_rng(6301+cell)
        if cell < 2:                                    # slivers of wood
            jag = .06*np.sin(x*4+cell*2)+.02*np.sin(x*17+1)
            shape = (.20+.07*cell-np.abs(y+.22*x+jag)-.12*np.abs(x))*14*(np.abs(x) < .9)
            shade = .78+.55*(y+.22*x+jag)
        else:                                           # angular grit and glass
            angles = np.arange(5)*2*np.pi/5+rng.uniform(-.5, .5, 5)
            shape = (1-np.max([(x*np.cos(a)+y*np.sin(a))/rng.uniform(.42, .8) for a in angles], 0))*9
            shade = .72+.30*np.sign(x*.8-y+.1)*np.clip(np.abs(x*.8-y+.1)*8, 0, 1)
        row, col = cell//2*size, cell % 2*size
        light[row:row+size, col:col+size], opacity[row:row+size, col:col+size] = shade, np.clip(shape, 0, 1)
    save_sprite("chip", light, opacity)

    for cell in range(4):
        if cell < 3:
            half = (.46, .34, .40)[cell]*np.clip(1-(x/.88)**2, 0, 1)**(.8, .7, 1.2)[cell]
            shape, shade = (half-np.abs(y+(.18*x*x-.08)*(cell == 1)))*12, .72-.30*np.exp(-(y/.05)**2)+.12*np.sin(x*17+np.abs(y)*9)
        else:                                           # a few needles
            shape = np.max([(.085-np.abs(y-k*(x+.9)))*22 for k in (-.35, -.12, .10, .33)], 0)*(np.abs(x) < .9)
            shade = .72+.1*x
        row, col = cell//2*size, cell % 2*size
        light[row:row+size, col:col+size], opacity[row:row+size, col:col+size] = shade, np.clip(shape, 0, 1)
    save_sprite("leaf", light, opacity)

    # A spark: bright head at the right, tail to the left. Oriented particles run along u.
    glow = np.exp(-(y/(.05+.10*np.clip((x+1)/2, 0, 1)))**2)*np.clip((x+.95)/1.6, 0, 1)**1.5*np.clip((.92-x)*8, 0, 1)
    save_sprite("spark", np.ones_like(glow), np.clip(glow*1.3, 0, 1))


def datablocks():
    blocks = {"dwEmitterNode": {"class": "ParticleEmitterNodeData", "timeMultiple": 1}}
    every, slivers, grit = (0, 1, 2, 3), (0, 1), (2, 3)
    # name: sprite, its cells, sizes, colours, opacity, life ms, period ms, speed, angles from the vertical, gravity, drag
    kinds = {
        "Dust": ("dust", every, (.5, 1.1, 1.7, 2.3), ((.55, .50, .43), (.50, .46, .40)), .34, 1500, 22, 1.7, (0, 80), -.02, 1.4),
        "WoodDust": ("dust", every, (.3, .8, 1.2, 1.6), ((.66, .55, .40), (.58, .48, .36)), .30, 1100, 26, 1.9, (0, 80), .01, 1.6),
        "BrickDust": ("dust", every, (.8, 1.9, 2.9, 3.8), ((.58, .47, .40), (.60, .53, .47)), .42, 2300, 28, 2.6, (0, 84), -.01, 1.3),
        "StoneDust": ("dust", every, (.8, 1.9, 2.9, 3.8), ((.63, .61, .57), (.56, .54, .50)), .42, 2300, 28, 2.6, (0, 84), -.01, 1.3),
        "Cloud": ("dust", every, (1.8, 3.6, 5.2, 6.8), ((.60, .56, .50), (.52, .48, .42)), .46, 3200, 52, 3.6, (0, 84), -.015, 1.1),
        # Stays low and drifts outwards after a collapse.
        "Haze": ("dust", every, (2.4, 5.0, 7.0, 9.0), ((.62, .58, .52), (.56, .53, .48)), .24, 8000, 95, 3.2, (74, 90), 0, .9),
        "Splinter": ("chip", slivers, (.17, .17, .16, .14), ((.62, .46, .28), (.44, .30, .18)), 1, 1000, 9, 5.5, (0, 75), 1, .3),
        "Grit": ("chip", grit, (.10, .10, .09, .08), ((.60, .57, .52), (.44, .42, .38)), 1, 900, 8, 4.8, (0, 75), 1, .3),
        "BrickGrit": ("chip", grit, (.10, .10, .09, .08), ((.52, .27, .20), (.62, .56, .48)), 1, 900, 8, 4.8, (0, 75), 1, .3),
        "Glint": ("chip", grit, (.07, .07, .06, .05), ((.82, .94, .95), (.60, .78, .78)), .85, 850, 6, 5.0, (0, 80), 1, .2),
        "Leaf": ("leaf", (0, 1, 2), (.15, .15, .14, .13), ((.34, .42, .18), (.44, .42, .20)), 1, 2600, 13, 3.6, (0, 85), .16, 1.3),
        "Needle": ("leaf", (3,), (.20, .20, .19, .18), ((.24, .33, .18), (.33, .35, .20)), 1, 2200, 12, 3.4, (0, 85), .22, 1.4),
        "Spark": ("spark", None, (.13, .12, .09, .04), ((1, .80, .45), (1, .62, .25)), 1, 520, 4, 8.5, (15, 88), .9, .4),
    }
    for kind, (sprite, cells, sizes, colours, opacity, life, period, speed, spread, gravity, drag) in kinds.items():
        image = f"art/destructibleWorld/{sprite}.color.dds"
        solid = opacity > .5
        names = []
        for i in range(max(len(cells or (0,)), 2)):
            colour, cell = colours[i % 2], cells and cells[i % len(cells)]
            particle = {
                "class": "ParticleData", "textureName": image, "animTexName": image,
                "lifetimeMS": life, "lifetimeVarianceMS": int(life*.3),
                "times": [0, .7, .9, 1] if solid else [0, .12, .5, 1], "sizes": [round(s*(1+.12*(-1)**i), 3) for s in sizes],
                "colors": [[*colour, opacity], [*colour, opacity], [*colour, opacity*.7], [*colour, 0]] if solid
                else [[*colour, 0], [*colour, opacity], [*colour, round(opacity*.6, 3)], [*colour, 0]],
                "gravityCoefficient": gravity, "inheritedVelFactor": 0, "dragCoefficient": drag,
                "spinInitialMin": 0, "spinInitialMax": 360,
                "spinRandomMin": -240 if solid else -22, "spinRandomMax": 240 if solid else 22, "useInvAlpha": kind != "Spark"}
            if cells:
                u, v = cell % 2/2, cell//2/2
                particle["textureCoords"] = [[u, v], [u, v+.5], [u+.5, v+.5], [u+.5, v]]
            names.append(f"dw{kind}Particle{'ABCD'[i]}")
            blocks[names[-1]] = particle
        emitter = {
            "class": "ParticleEmitterData", "particles": " ".join(names), "ejectionPeriodMS": period,
            "periodVarianceMS": period//4, "ejectionVelocity": speed, "velocityVariance": round(speed*.45, 2),
            "thetaMin": spread[0], "thetaMax": spread[1], "blendStyle": "NORMAL", "softParticles": 0 if solid else 1}
        if kind == "Spark":
            emitter |= {"blendStyle": "ADDITIVE", "orientParticles": True, "orientOnVelocity": True, "useLighting": False}
        elif kind == "Haze":
            emitter |= {"ejectionOffset": .6, "softnessDistance": 1.5}
        blocks[f"dw{kind}Emitter"] = emitter
    for name, block in blocks.items():
        block["name"] = name
    (ART / "effects.datablocks.json").write_text(json.dumps(blocks, indent=1)+"\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    sounds()
    sprites()
    datablocks()
