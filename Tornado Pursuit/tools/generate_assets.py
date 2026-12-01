"""Regenerate original cloud sprites, storm audio, and wooden debris meshes."""
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image
import soundfile as sf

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


def particle_data():
    definitions = {'tpEmitterNode': {'class': 'ParticleEmitterNodeData', 'timeMultiple': 1}}
    family = {
        'Funnel': ([14, 23, 38, 60, 90, 135, 190, 265], (.50, .54, .57), .34, 1160, 70, False),
        'Scud': ([60, 95, 145, 215, 320], (.49, .53, .56), .31, 1940, 95, False),
        'Dust': ([11, 21, 35, 53, 82, 118], (.39, .37, .34), .36, 1250, 96, True),
        'Spray': ([11, 21, 35, 53, 82, 118], (.67, .72, .75), .26, 900, 96, False),
    }
    for kind, (sizes, color, opacity, life, period, dusty) in family.items():
        for i, size in enumerate(sizes, 1):
            particle, emitter = f'tp{kind}Particle{i}', f'tp{kind}Emitter{i}'
            image = 'art/tornadoPursuit/' + ('dust.color.dds' if dusty else 'condensation.color.dds')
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
    particle_data()
    audio()
    wood()
