"""Two films with sound, each from one file of data and nothing else. Run after scripts/setup.sh."""
import argparse
import json
import os
from pathlib import Path
import platform
import subprocess as sp
import sys
import time

sys.dont_write_bytecode = True
from media import digest, inspect

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ENGINE = ROOT / 'scripts/blood-engine'


def run(cwd, label, argv, times):
    """Collect elapsed time and wait4 peak RSS, including subprocesses reported by the OS."""
    start = time.perf_counter_ns()
    with (cwd / (label + '.log')).open('wb') as log:
        child = sp.Popen(argv, cwd=cwd, stdout=log)
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
    if child.returncode:
        raise RuntimeError(f'{label} failed in {cwd}, exit {child.returncode}')
    times[label] = dict(seconds=(time.perf_counter_ns() - start) / 1e9,
                        peak_kib=usage.ru_maxrss // (1024 if sys.platform == 'darwin' else 1))
    return (cwd / (label + '.log')).read_text()


def compile_tools(out):
    times = {}
    shell = 'set -e; source "$1/scripts/env.sh"; engine_packages; engine_toolchain; "$BLOOD" '
    for label, cmd in [('version', '--version'), ('build', 'build assemble.main -o "$2/assemble"'),
                       ('probe', 'build analytic.main -o "$2/analytic"')]:
        run(out, label, ['bash', '-c', shell + cmd, 'bash', ROOT, out], times)
    return times


def exercise(out, key):
    d = out / key
    d.mkdir()
    times = {}
    start = time.perf_counter_ns()
    data = (HERE / f'{key}.json').read_bytes()
    (d / 'input.json').write_bytes(data)
    doc = json.loads(data)
    c = doc['profile']['clock']
    fps, count = c['fps'], c['frames']
    window = ['--from', f'0/{fps}', '--to', f'{count}/{fps}', '--fps', str(fps)]
    times['read_input'] = dict(seconds=(time.perf_counter_ns() - start) / 1e9)

    build = [out / 'assemble', 'build', 'input.json']
    run(d, 'build', [*build, '.'], times)
    for cmd, opts in [('check', window), ('render', ['--time', f'6/{fps}', '--out', 'still']),
                      # Frames that are not averaged with their neighbours are the ones that render draws.
                      ('film', [*window, '--steady', '0', '--frames', '--out', 'film'])]:
        camera = [] if cmd == 'check' else ['--camera', 'Eye']
        log = run(d, cmd, [ENGINE, cmd, 'scene.json', *camera, *opts], times)
        assert json.loads(log)['ok']
    run(d, 'join', [out / 'assemble', 'join', 'out.mp4', 'mix.wav', 'film/Eye.mp4'], times)

    measures = json.loads((d / 'report.json').read_text())
    assert measures['position'] < 1e-4 and measures['contact'] < 1e-4 and measures['rotation'] < 1e-5
    assert measures['weight'] < 1e-5 and measures['max_motion'] > .1 and measures['contacts'] == 2
    assert measures['poses'] == count * c['steps'] + 1
    assert measures['joints'] == len(doc['profile']['bones'])
    (d / 'repeat').mkdir()
    run(d, 'repeat', [*build, 'repeat'], times)
    for name in ['model.glb', 'mix.wav', 'report.json', 'scene.json']:
        assert (d / name).read_bytes() == (d / 'repeat' / name).read_bytes()
    (d / 'mute').mkdir()
    quiet = json.loads(data)
    quiet['profile']['cues'] = []
    (d / 'mute/input.json').write_text(json.dumps(quiet))
    run(d, 'mute', [out / 'assemble', 'build', 'mute/input.json', 'mute'], times)
    test = run(d, 'skin', [out / 'analytic', 'input.json', 'model.glb', 'mute/model.glb'], times)
    shapes(out, d, doc, times)
    media = inspect(d, doc)
    result = dict(time=times, geometry=measures, probe=json.loads(test), media=media,
                  sha256={k: digest((d / k).read_bytes()) for k in
                          ['input.json', 'model.glb', 'mix.wav', 'scene.json', 'out.mp4']})
    (d / 'evidence.json').write_text(json.dumps(result, indent=2) + '\n')
    print(key, measures, times['build'], times['film'], flush=True)
    return result


def shapes(out, d, doc, times):
    """Surfaces from lines of JSON on this skeleton, then the same surfaces on a taller one."""
    doc = json.loads(json.dumps(doc))
    names = ['Trim', 'Rail', 'Tips']
    doc['profile']['reuse'] = [dict(surface=i, name=n, roughness=.5) for i, n in enumerate(names)]
    doc['scene']['bind'] += [dict(nodes='Unit/Shell/' + n, material=m) for n, m in zip(names, ['Coat', 'Axis', 'Tip'])]
    forms = json.loads((ROOT / 'kits/pattern/sample.json').read_text())
    (d / 'forms.jsonl').write_text('\n'.join(map(json.dumps, forms)) + '\n')
    tool = out / 'assemble'
    for name in ('shape', 'taller'):
        (d / name).mkdir()
        (d / name / 'input.json').write_text(json.dumps(doc))
        source = ['forms', f'{name}/input.json', 'forms.jsonl'] if name == 'shape' else [
            'rebind', f'{name}/input.json', 'shape/new.glb']
        run(d, source[0], [tool, *source, f'{name}/new.glb'], times)
        run(d, name, [tool, 'build', f'{name}/input.json', name, f'{name}/new.glb'], times)
        run(d, name + '-check', [ENGINE, 'check', f'{name}/scene.json'], times)
        doc['profile']['bones'][1]['pivot']['y'] += .05
    plain, more, tall = (json.loads((d / n / 'report.json').read_text()) for n in ('.', 'shape', 'taller'))
    assert more['vertices'] == tall['vertices'] == plain['vertices'] + 648
    assert (d / 'shape/new.glb').read_bytes() != (d / 'taller/new.glb').read_bytes()


def main():
    if not __debug__:
        sys.exit('Enable Python assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', required=True, type=Path)
    out = parser.parse_args().out.resolve()
    out.mkdir(parents=True)
    ref = sp.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    summary = dict(head=ref, system=platform.system(), machine=platform.machine(),
                   compile=compile_tools(out))
    summary['assemble'] = digest((out / 'assemble').read_bytes())
    for key in 'ab':
        summary[key] = exercise(out, key)
        assert summary['assemble'] == digest((out / 'assemble').read_bytes())
    a, b = summary['a'], summary['b']
    for name in ['joints', 'vertices', 'triangles', 'poses']:
        assert a['geometry'][name] != b['geometry'][name]
    assert b['probe']['travel'] > a['probe']['travel']
    assert b['probe']['flags'] < a['probe']['flags'] and b['probe']['sweep'] < a['probe']['sweep']
    for key in a['sha256']:
        assert a['sha256'][key] != b['sha256'][key]
    (out / 'results.json').write_text(json.dumps(summary, indent=2) + '\n')
    print('ok', out / 'results.json')


if __name__ == '__main__':
    main()
