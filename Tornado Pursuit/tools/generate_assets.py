"""Regenerate original cloud sprites, storm audio, and wooden debris meshes."""
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image

ART = Path(__file__).resolve().parents[1] / 'mod/art/tornadoPursuit'
ART.mkdir(parents=True, exist_ok=True)
rng = np.random.default_rng(75391)


def puff(name, warm):
    size = 128
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    noise = np.zeros((size, size))
    for resolution, amplitude in [(5, .32), (11, .23), (23, .13), (47, .075)]:
        tile = Image.fromarray(rng.random((resolution, resolution), dtype=np.float32))
        noise += np.asarray(tile.resize((size, size), Image.Resampling.BICUBIC)) * amplitude
    lobes = np.zeros_like(noise)
    for _ in range(15):
        cx, cy = rng.uniform(-.59, .59, 2)
        lobes = np.maximum(lobes, np.exp(-((x-cx)**2 + (y-cy)**2) / rng.uniform(.06, .22)))
    radial = np.clip(1 - (x*x + y*y), 0, 1)
    opacity = np.clip((lobes * .69 + noise - .28) * 2.1, 0, 1) * radial**1.16
    light = np.clip(.46 + noise*.66 - y*.09, .29, .87)
    rgb = np.array([.67, .61, .54] if warm else [.78, .82, .85])
    rgba = np.dstack([light[:, :, None] * rgb, opacity])
    Image.fromarray(np.uint8(rgba*255)).save(ART / f'{name}.color.dds', pixel_format='DXT5')


def condensation_wisp():
    # A softer, stretched sheet of condensation breaks up repeated round cloud puffs.
    size = 256
    local_rng = np.random.default_rng(51412)
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    noise = np.zeros_like(x)
    for w, h, weight in [(5, 4, .48), (13, 8, .30), (31, 18, .15), (67, 36, .07)]:
        grid = Image.fromarray(local_rng.random((h, w), dtype=np.float32))
        noise += weight * np.asarray(grid.resize((size, size), Image.Resampling.BICUBIC))
    bend = y + .23*x + .14*np.sin(x*3.6)
    edge = np.clip(1 - x*x - 1.35*bend*bend, 0, 1)
    density = np.clip((noise-.31)*1.65 + edge*.38, 0, 1)
    opacity = edge**1.4 * density * np.clip(1-y*y, 0, 1)
    light = .61 + .22*noise - .04*bend
    rgb = light[:, :, None] * np.array([.78, .82, .85])
    Image.fromarray(np.uint8(np.dstack([rgb, opacity])*255)).save(
        ART / 'wisp.color.dds', pixel_format='DXT5')


def wall_cloud():
    """Feather the edge of a low cloud deck so it blends into the level sky."""
    size = 512
    y, x = np.mgrid[-1:1:complex(size), -1:1:complex(size)]
    noise = np.zeros_like(x)
    cloud_rng = np.random.default_rng(28416)
    for w, h, weight in [(6, 5, .47), (15, 12, .28), (36, 27, .15), (87, 64, .07), (181, 144, .03)]:
        grid = Image.fromarray(cloud_rng.random((h, w), dtype=np.float32))
        noise += weight * np.asarray(grid.resize((size, size), Image.Resampling.BICUBIC))
    radius = np.sqrt((x+.07*np.sin(y*5))**2 + (y-.11*np.sin(3*x))**2)
    edge = np.clip((1.01-radius+(noise-.5)*.48)/.43, 0, 1)
    opacity = edge*edge*(3-2*edge)*np.clip(.77+(noise-.5)*.6, .52, .94)
    light = np.clip(.54+(noise-.5)*.59 + .17*radius - .06*x, .32, .86)
    rgb = light[:, :, None]*np.array([.85,.90,.95])
    Image.fromarray(np.uint8(rgb*255)).save(ART / 'wallcloud.color.dds', pixel_format='DXT1')
    Image.fromarray(np.uint8(opacity*255)).save(ART / 'wallcloud_opacity.data.png')

    # A dipping cloud base with a higher, irregular perimeter, seen from underneath.
    divisions = 12
    positions, normals, uvs, triangles = [], [], [], []
    for row in range(divisions+1):
        for column in range(divisions+1):
            u, v = column/divisions, row/divisions
            dx, dy = 2*u-1, 2*v-1
            z = .27*(dx*dx+dy*dy)+.055*math.sin(dx*7+dy*2)*math.cos(dy*6)
            positions.extend([dx,dy,round(z,4)])
            dzdx = .54*dx + .385*math.cos(dx*7+dy*2)*math.cos(dy*6)
            dzdy = .54*dy + .11*math.cos(dx*7+dy*2)*math.cos(dy*6) - .33*math.sin(dx*7+dy*2)*math.sin(dy*6)
            length = math.sqrt(1+dzdx*dzdx+dzdy*dzdy)
            normals.extend([dzdx/length,dzdy/length,-1/length])
            uvs.extend([u,v])
            if column < divisions and row < divisions:
                a = row*(divisions+1)+column
                b = a+divisions+1
                triangles.extend([a,b,a+1,a+1,b,b+1])
    def numbers(values):
        return ' '.join(f'{value:.5g}' for value in values)
    (ART / 'wallcloud.dae').write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit meter="1" name="meter"/><up_axis>Z_UP</up_axis></asset>
<library_effects><effect id="cloud-fx"><profile_COMMON><technique sid="common"><lambert><diffuse><color>1 1 1 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials><material id="tpStormWallCloud" name="tpStormWallCloud"><instance_effect url="#cloud-fx"/></material></library_materials>
<library_geometries><geometry id="deck"><mesh>
<source id="coords"><float_array id="xyz" count="{len(positions)}">{numbers(positions)}</float_array><technique_common><accessor source="#xyz" count="{len(positions)//3}" stride="3"><param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common></source>
<source id="normals"><float_array id="nxyz" count="{len(normals)}">{numbers(normals)}</float_array><technique_common><accessor source="#nxyz" count="{len(normals)//3}" stride="3"><param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common></source>
<source id="uv"><float_array id="st" count="{len(uvs)}">{numbers(uvs)}</float_array><technique_common><accessor source="#st" count="{len(uvs)//2}" stride="2"><param name="S" type="float"/><param name="T" type="float"/></accessor></technique_common></source>
<vertices id="verts"><input semantic="POSITION" source="#coords"/></vertices>
<triangles material="wall" count="{len(triangles)//3}"><input semantic="VERTEX" source="#verts" offset="0"/><input semantic="NORMAL" source="#normals" offset="0"/><input semantic="TEXCOORD" source="#uv" offset="0" set="0"/><p>{numbers(triangles)}</p></triangles>
</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="Scene"><node id="WallCloud"><instance_geometry url="#deck"><bind_material><technique_common><instance_material symbol="wall" target="#tpStormWallCloud"/></technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#Scene"/></scene></COLLADA>
''', encoding='utf-8', newline='\n')
    material = {'name':'tpStormWallCloud','mapTo':'tpStormWallCloud','class':'Material','version':1.5,
                'doubleSided':True,'translucent':True,'translucentBlendOp':'LerpAlpha','castShadows':False,
                'Stages':[{'baseColorMap':'/art/tornadoPursuit/wallcloud.color.dds','roughnessFactor':1,
                           'opacityMap':'/art/tornadoPursuit/wallcloud_opacity.data.png'}]}
    (ART / 'cloud.materials.json').write_text(json.dumps({'tpStormWallCloud':material},indent=2)+'\n',
                                              encoding='utf-8', newline='\n')


def particle_data():
    definitions = {'tpEmitterNode': {'class': 'ParticleEmitterNodeData', 'timeMultiple': 1}}
    family = {
        'Funnel': ([14, 23, 38, 60, 90, 135, 190, 265], (.50, .54, .57), .34, 1160, 70, False),
        'Scud': ([60, 95, 145, 215, 320], (.49, .53, .56), .31, 1940, 95, False),
        'Dust': ([11, 21, 35, 53, 82, 118], (.40, .42, .44), .33, 1250, 96, True),
        'Spray': ([11, 21, 35, 53, 82, 118], (.67, .72, .75), .26, 900, 96, False),
    }
    for kind, (sizes, color, opacity, life, period, dusty) in family.items():
        for i, size in enumerate(sizes, 1):
            particle, emitter = f'tp{kind}Particle{i}', f'tp{kind}Emitter{i}'
            image = 'art/tornadoPursuit/' + ('dust.color.dds' if dusty else 'condensation.color.dds')
            if kind == 'Scud' or (kind == 'Funnel' and i % 2 == 0):
                image = 'art/tornadoPursuit/wisp.color.dds'
            definitions[particle] = {
                'class': 'ParticleData', 'textureName': image, 'animTexName': image,
                'lifetimeMS': life, 'lifetimeVarianceMS': int(life*.22),
                'times': [0, .14, .54, 1], 'sizes': [round(size*x, 2) for x in (.78, .95, 1.04, 1.3)],
                'colors': [[*color, 0], [*color, opacity], [*color, opacity*.65], [*color, 0]],
                'gravityCoefficient': -.08 if dusty else -.025, 'inheritedVelFactor': 0,
                'spinRandomMin': -30, 'spinRandomMax': 30, 'dragCoefficient': .2, 'useInvAlpha': True,
            }
            definitions[emitter] = {
                'class': 'ParticleEmitterData', 'particles': particle, 'ejectionPeriodMS': period,
                'periodVarianceMS': 17, 'ejectionVelocity': 3 if dusty else 1.3, 'velocityVariance': .6,
                'thetaMin': 15, 'thetaMax': 80, 'blendStyle': 'NORMAL', 'softParticles': 1,
            }
    for name, data in definitions.items():
        data['name'] = name
    (ART / 'storm.datablocks.json').write_text(json.dumps(definitions, indent=2) + '\n', encoding='utf-8', newline='\n')


def audio():
    import soundfile as sf

    rate = 22050
    t = np.arange(rate * 7) / rate
    phase = 2*np.pi * (409*t - 32 * np.sin(2*np.pi*t/7)/ (2*np.pi/7))
    envelope = np.sin(np.pi*t/7) ** .6
    siren = envelope * (.42*np.sin(phase) + .16*np.sin(2*phase) + .095*np.sin(3*phase))
    siren *= .82 + .18*np.sin(2*np.pi*6*t)
    sf.write(ART / 'warning.ogg', siren*.67, rate, format='OGG', subtype='VORBIS')

    frequencies = np.fft.rfftfreq(t.size, 1/rate)
    spectrum = np.fft.rfft(rng.normal(size=t.size))
    spectrum *= (frequencies / (frequencies + 36)) / (1 + (frequencies/155)**1.27)
    roar = np.fft.irfft(spectrum)
    roar = roar / np.std(roar)
    roar = np.tanh(roar*.43 + .13 * np.sin(2*np.pi*33*t))
    roar *= (.62 + .21*np.sin(2*np.pi*t/1.4) + .11*np.cos(2*np.pi*t/.7)) * envelope**.35
    sf.write(ART / 'vortex.ogg', roar*.60, rate, format='OGG', subtype='VORBIS')


def thunder():
    # A crack, then a rumble that rolls away.
    import soundfile as sf

    local_rng = np.random.default_rng(60127)
    rate = 22050
    t = np.arange(int(rate * 5.5)) / rate
    frequencies = np.fft.rfftfreq(t.size, 1/rate)

    def noise(center, steepness):
        spectrum = np.fft.rfft(local_rng.normal(size=t.size))
        spectrum *= (frequencies / (frequencies + 28)) / (1 + (frequencies/center)**steepness)
        signal = np.fft.irfft(spectrum, t.size)
        return signal / np.std(signal)

    crack = noise(2600, 1.6) * np.exp(-t/.09) * np.minimum(1, t/.004)
    rolls = np.zeros_like(t)
    for start, strength, length in [(.05, 1, .7), (.55, .75, .8), (1.15, .85, .9), (2.0, .5, 1.1), (3.0, .3, 1.0)]:
        since = np.clip(t-start, 0, None)
        rolls += strength * np.minimum(1, since/.06) * np.exp(-since/length)
    sound = np.tanh(.55*crack + .42*noise(130, 1.5)*rolls)
    sound *= np.minimum(1, (t[-1]-t)/.8)
    sf.write(ART / 'thunder.ogg', sound*.75, rate, format='OGG', subtype='VORBIS')


def mesh(name, boards):
    vertices, triangles = [], []
    sides = [(0, 2, 1, 3), (4, 5, 6, 7), (0, 1, 4, 5),
             (2, 6, 3, 7), (0, 4, 2, 6), (1, 3, 5, 7)]
    for center, extent, angles in boards:
        offset = len(vertices)
        ax, ay = angles
        for bits in range(8):
            x, y, z = (extent[j] * (.5 if bits & (1 << j) else -.5) for j in range(3))
            x, z = x*math.cos(ax)+z*math.sin(ax), z*math.cos(ax)-x*math.sin(ax)
            x, y = x*math.cos(ay)-y*math.sin(ay), x*math.sin(ay)+y*math.cos(ay)
            vertices.append(tuple(round(a+b, 4) for a,b in zip(center,(x,y,z))))
        for a,b,c,d in sides:
            triangles.extend([offset+a,offset+b,offset+c,offset+c,offset+b,offset+d])
    floats = ' '.join(str(v) for vertex in vertices for v in vertex)
    indices = ' '.join(map(str, triangles))
    (ART / f'{name}.dae').write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit meter="1" name="meter"/><up_axis>Z_UP</up_axis></asset>
<library_effects><effect id="wood-fx"><profile_COMMON><technique sid="common"><lambert><diffuse><color>0.25 0.16 0.08 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials><material id="tpStormWood" name="tpStormWood"><instance_effect url="#wood-fx"/></material></library_materials>
<library_geometries><geometry id="boards" name="{name}"><mesh>
<source id="pos"><float_array id="arr" count="{len(vertices)*3}">{floats}</float_array><technique_common><accessor source="#arr" count="{len(vertices)}" stride="3"><param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common></source>
<vertices id="vertices"><input semantic="POSITION" source="#pos"/></vertices>
<triangles count="{len(triangles)//3}" material="wood"><input semantic="VERTEX" source="#vertices" offset="0"/><p>{indices}</p></triangles>
</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="Scene"><node id="{name}" name="{name}"><instance_geometry url="#boards"><bind_material><technique_common><instance_material symbol="wood" target="#tpStormWood"/></technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#Scene"/></scene></COLLADA>
''', encoding='utf-8')


def wood():
    mesh('branch', [((0,0,0),(2.0,.13,.12),(0,.18)),
                    ((.28,.29,.05),(1.25,.075,.085),(-.12,.68)),
                    ((-.35,-.25,.08),(.95,.07,.068),(.2,.96)),
                    ((.61,.37,.12),(.65,.045,.05),(-.12,1.25))])
    mesh('board', [((0,0,0),(2.15,.16,.065),(0,0))])
    mesh('fence', [((x,0,.72),(.16,.16,1.44),(0,0)) for x in (-1.35,1.35)] +
                  [((0,-.12,z),(2.86,.075,.18),(0,0)) for z in (.55,1.14)])
    mesh('shed', [((x,y,1.20),(.12,.12,2.4),(0,0)) for x in (-1.25,1.25) for y in (-1,1)] +
         [((x,1,1.17),(.26,.095,2.34),(0,0)) for x in np.linspace(-1.2,1.2,10)] +
         [((x,-1,1.17),(.26,.095,2.34),(0,0)) for x in (-1.2,-.96,-.72,.72,.96,1.2)] +
         [((x,y,1.17),(.095,.25,2.34),(0,0)) for x in (-1.24,1.24) for y in np.linspace(-.88,.88,8)] +
         [((x,0,2.55),(1.55,2.35,.11),(-.37 if x<0 else .37,0)) for x in (-.68,.68)])
    (ART / 'materials.json').write_text(json.dumps({'tpStormWood': {
        'name': 'tpStormWood', 'mapTo': 'tpStormWood', 'class': 'Material', 'version': 1.5,
        'Stages': [{'baseColorFactor': [.24,.16,.09,1], 'roughnessFactor': .87}] }}, indent=2)+'\n', encoding='utf-8')


if __name__ == '__main__':
    puff('condensation', False)
    puff('dust', True)
    condensation_wisp()
    wall_cloud()
    particle_data()
    audio()
    thunder()
    wood()
