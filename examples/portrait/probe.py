"""Offscreen Metal regression checks for the generated neutral portrait."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np

from film import PRESET, poses, timeline


def check(app, resources):
    width, height = 576, 324
    frames = [42, 127, 178, 265, 394, 455, 127]
    commands = timeline(poses(resources), json.loads(PRESET.read_text()), 0, None, None)[1].splitlines(True)

    def render(folder, indices):
        env = {k: v for k, v in os.environ.items() if not k.startswith("PORTRAIT_")}
        env.update(PORTRAIT_RESOURCES=str(folder), PORTRAIT_WIDTH=str(width),
                   PORTRAIT_HEIGHT=str(height), PORTRAIT_APERTURE_SAMPLES="1")
        raw = subprocess.check_output([app, "--studio"], env=env,
                                      input=b"".join(commands[i] for i in indices))
        return np.frombuffer(raw, np.uint8).reshape(len(indices), height, width, 4)[..., :3].astype(float)

    rgb = render(resources, frames)
    np.testing.assert_allclose(rgb[-1], rgb[1], atol=1)
    if np.min(rgb.std(axis=(1, 2, 3))) < 12 or np.min(np.abs(np.diff(rgb, axis=0)).mean(axis=(1, 2, 3))) < 5:
        raise AssertionError("Expected a visible, moving subject across all four shots")

    # The fixture has no dust particles. Even then, rear facial hairs must fail
    # the depth test on opaque surfaces. Compare with an independent discard.
    source = (resources / "Fur.metal").read_text()
    vertex = "return Lash{project(p,v),"
    fragment = "fragment float4 eyebrow(Lash in [[stage_in]]){"
    if source.count(vertex) != 2 or source.count(fragment) != 1:
        raise AssertionError("Update the probe for the new facial hair shader")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp).resolve()
        for item in resources.iterdir():
            if item.name != "Fur.metal":
                (folder / item.name).symlink_to(item)
        shader = folder / "Fur.metal"
        shader.write_text(source.replace(vertex, "float4 qdepth=project(p,v);qdepth.z=.97f*qdepth.w;return Lash{qdepth,"))
        behind = render(folder, [127])[0]
        shader.write_text(source.replace(fragment, fragment + "discard_fragment();"))
        hidden = render(folder, [127])[0]
    roi = np.s_[103:265, 186:389, :]
    leak = np.abs(behind[roi] - hidden[roi]).mean()
    signal = np.abs(rgb[1][roi] - hidden[roi]).mean()
    print(f"Metal: {len(frames)} frames, repeat seek OK, hair signal {signal:.5f}, rear leak {leak:.5f}")
    if signal < .1 or leak > .05:
        raise AssertionError("Check facial hair visibility and depth when dust is absent")


if __name__ == "__main__":
    check(*[Path(arg).resolve() for arg in sys.argv[1:]])
