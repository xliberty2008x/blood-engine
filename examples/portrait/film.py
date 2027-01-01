"""Track a stationary rig, feed a BGRA Metal host, mux and verify a portrait."""
from argparse import ArgumentParser
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
from time import perf_counter
import wave

import numpy as np


FPS, KEY_HZ, SR = 60, 30, 48000
STEP = SR // FPS
PRESET = Path(__file__).with_name("preset.json")


def poses(folder):
    """Read only animation from the same resource stream as the host."""
    doc = json.loads((folder / "Clips.json").read_text(encoding="utf-8"))
    n, count = len(doc["joints"]), doc["frames"]
    with (folder / "Portrait.bin").open("rb") as f:
        parent = np.fromfile(f, "<i4", n)
        bind = np.fromfile(f, "<f4", n * 12).reshape(n, 3, 4)
        f.seek(64 * doc["vertices"] + 12 * doc["triangles"], 1)
        keys = np.fromfile(f, "<f4", count * n * 10).reshape(count, n, 10)
        root = np.fromfile(f, "<f4", count * 2).reshape(count, 2)
    if doc["joints"][5] != "head" or not np.array_equal(parent[:6], np.arange(-1, 5)):
        raise ValueError("Use the portrait fixture hierarchy with the head at joint 5")
    clips = {c["key"]: (i, c) for i, c in enumerate(doc["clips"])}
    return clips, bind[5], keys[:, :6], root


def head_matrices(bind, keys):
    """Skull palette in the authored poses. Local keys hold [T, q.xyzw, S]."""
    mats = np.broadcast_to(np.eye(4), (*keys.shape[:2], 4, 4)).copy()
    mats[:, :, :3, 3] = keys[:, :, :3]
    q = keys[:, :, 3:7].astype(float)
    lengths = np.linalg.norm(q, axis=-1, keepdims=True)
    if not np.all(lengths > 0) or not np.isfinite(keys).all():
        raise ValueError("Check pose values and quaternion lengths")
    q /= lengths
    axis = np.cross(q[:, :, None, :3], np.eye(3)).swapaxes(-1, -2)
    mats[:, :, :3, :3] = (np.eye(3) + 2 * (q[:, :, 3:, None] * axis + axis @ axis)) * keys[:, :, None, 7:]
    world = np.broadcast_to(np.eye(4), (len(keys), 4, 4))
    for joint in range(6):
        world = world @ mats[:, joint]
    return (world @ np.vstack([bind, [0, 0, 0, 1]]))[:, :3]


def camera(assets, shot):
    clips, bind, keys, root = assets
    index, clip = clips[shot["clip"]]
    count, radius = shot["frames"], shot["tracking_radius"]
    if not 1 <= count <= 2 * clip["frames"] or radius < 0 or shot["light"] not in (0, 1, 2):
        raise ValueError("Check shot duration, tracking radius and light index")
    start = clip["start"]
    span = slice(start, start + clip["frames"] + 1)
    if np.any(root[span]) or len(root[span]) != clip["frames"] + 1:
        raise ValueError("Camera tracking needs a stationary root and the last pose key")
    # Smooth just the camera. Animation still runs at exact half-key intervals.
    pose = head_matrices(bind, keys[span])
    kernel = np.hanning(2 * radius + 3)[1:-1]
    pad = np.pad(pose, ((radius, radius), (0, 0), (0, 0)), mode="edge")
    path = np.lib.stride_tricks.sliding_window_view(pad, len(kernel), axis=0) @ (kernel / kernel.sum())
    knots = np.asarray(shot["waypoints"], dtype=float)
    if (knots.ndim != 2 or knots.shape[1] != 7 or not np.isfinite(knots).all() or
            knots[0, 0] != 0 or knots[-1, 0] != 1 or np.any(np.diff(knots[:, 0]) <= 0)
            or np.any(knots[:, 3] <= 0)):
        raise ValueError("Each waypoint needs increasing time 0..1, two angles, positive span and XYZ")
    frames = []
    for j in range(count):
        x = j / max(count - 1, 1)
        k = np.searchsorted(knots[1:, 0], x)
        a, b = knots[k:k+2]
        t = (x - a[0]) / (b[0] - a[0])
        params = a[1:] + (b[1:] - a[1:]) * t * t * (3 - 2*t)
        matrix = .5 * (path[j//2] + path[(j+1)//2])
        xyz = matrix @ [*params[3:], 1]
        values = " ".join(f"{v:.8f}" for v in (*params[:3], *xyz))
        frames.append(f"{index} {j/2:.3f} {values} {shot['light']}\n")
    return frames


def clip_pcm(folder, shot, clip):
    with wave.open(str(folder / shot["wav"])) as reader:
        if (reader.getframerate(), reader.getnchannels(), reader.getsampwidth()) != (SR, 1, 2):
            raise ValueError("Use mono 48 kHz, 16-bit PCM WAV")
        source = reader.readframes(shot["frames"] * STEP)
    samples = np.frombuffer(source, "<i2").copy()
    if len(samples) != shot["frames"] * STEP or not samples.any():
        raise ValueError("Use non-silent audio covering the shot")
    if shot["frames"] < 2 * clip["frames"]:
        fade = min(len(samples), 1200)
        samples[-fade:] = np.rint(samples[-fade:] * np.linspace(1, 0, fade))
    return samples.tobytes()


def timeline(assets, preset, start, count, audio):
    if (preset["fps"], preset["key_hz"]) != (FPS, KEY_HZ):
        raise ValueError("Use 60 Hz film and 30 Hz rig keys")
    end = sum(s["frames"] for s in preset["shots"])
    stop = end if count is None else start + count
    if not 0 <= start < stop <= end:
        raise ValueError(f"Request frames within the film, 0..{end-1}")
    chapters, commands, pcm = [], [], bytearray()
    pos = 0
    for shot in preset["shots"]:
        # Slice only after tracking so single-frame renders retain the full path.
        first = max(start - pos, 0)
        last = min(stop - pos, shot["frames"])
        pos += shot["frames"]
        if first >= last:
            continue
        clip = assets[0][shot["clip"]][1]
        cues = [len(commands) + 2*k - first for k in clip.get("barks", []) if first <= 2*k < last]
        chapters.append(dict(title=shot["title"], start=len(commands), frames=last-first, barks=cues))
        commands.extend(camera(assets, shot)[first:last])
        if audio:
            pcm.extend(clip_pcm(audio, shot, clip)[2*first*STEP:2*last*STEP])
    return chapters, "".join(commands).encode("ascii"), bytes(pcm)


def sync(before, after):
    """Estimate delay via full linear cross-correlation, preserving the zero-lag score."""
    a, b = before.astype(float), after.astype(float)
    a -= a.mean()
    b -= b.mean()
    magnitude = np.sqrt(np.dot(a, a) * np.dot(b, b))
    if not magnitude > 1.e-10:
        raise ValueError("Cannot compare an empty or silent interval")
    n = 1 << (2*len(a)-1).bit_length()
    cross = np.fft.irfft(np.fft.rfft(b, n) * np.fft.rfft(a, n).conj(), n)
    lag = int(cross.argmax())
    lag = lag-n if lag >= n//2 else lag
    corr = float(cross[0]/magnitude)
    if not (corr > .975 and abs(lag) <= 48):
        raise ValueError(f"AAC registration error, {lag} samples, r={corr:.4f}")
    return dict(correlation=round(corr, 6), lag_samples=lag)


def audit(movie, chapters, pcm, size):
    info = json.loads(sp.check_output([
        "ffprobe", "-v", "error", "-count_frames", "-show_chapters", "-show_streams", "-of", "json", movie]))
    tracks = {s["codec_type"]: s for s in info["streams"]}
    n = sum(c["frames"] for c in chapters)
    v = tracks["video"]
    if (v["width"], v["height"], v["avg_frame_rate"], int(v["nb_read_frames"]), v["codec_name"]) != (
            *size, f"{FPS}/1", n, "h264"):
        raise ValueError("Video properties differ from preset")
    if bool(pcm) != ("audio" in tracks) or len(chapters) != len(info["chapters"]):
        raise ValueError("Unexpected audio stream or chapter count")
    for track in [v, tracks["audio"]] if pcm else [v]:
        if abs(float(track["start_time"])) > .001 or abs(float(track["duration"]) - n/FPS) > .002:
            raise ValueError("Timeline drift detected")
    for cut, entry in zip(chapters, info["chapters"]):
        first, last = cut["start"], cut["start"] + cut["frames"]
        if (abs(float(entry["start_time"]) - first/FPS) > .001 or
                abs(float(entry["end_time"]) - last/FPS) > .001 or entry["tags"]["title"] != cut["title"]):
            raise ValueError("Chapter metadata differs from edit")
    if not pcm:
        return {}
    a = tracks["audio"]
    if (int(a["sample_rate"]), a["channels"], a["codec_name"]) != (SR, 1, "aac"):
        raise ValueError("Expected mono AAC at 48 kHz")
    decoded = np.frombuffer(sp.check_output(["ffmpeg", "-v", "error", "-i", movie, "-map", "0:a:0",
                                            "-f", "f32le", "pipe:1"]), "<f4")
    original = np.frombuffer(pcm, "<i2")
    # AAC pads the last 1024-sample block for some preview lengths.
    if not 0 <= len(decoded)-len(original) < 1024 or not np.isfinite(decoded).all() or abs(decoded).max() >= .999:
        raise ValueError("Audio missing, padded beyond an AAC block or overloaded")
    decoded = decoded[:len(original)]
    energy_sum = np.cumsum(np.r_[0., np.pad(decoded.astype(float)**2, (240, 239))])
    energy = energy_sum[480:] - energy_sum[:-480]
    offsets = []
    for cut in chapters:
        first = cut["start"] * STEP
        span = slice(first, first + cut["frames"] * STEP)
        cut["aac"] = sync(original[span], decoded[span])
        for frame in cut["barks"]:
            lo, hi = max(0, frame-6) * STEP, min(n, frame+6) * STEP
            shift = int(energy[lo:hi].argmax()) + lo - frame*STEP
            if abs(shift) > STEP:
                raise ValueError("Peak energy outside one frame of peak jaw opening")
            offsets.append(round(shift * 1000/SR, 3))
    return dict(audio="mono AAC 48 kHz", bark_peak_minus_opening_ms=offsets)


def encoder(tmp, movie, chapters, pcm, size, crf):
    meta = [";FFMETADATA1", "title=Portrait", "artist=Blood Engine"]
    for shot in chapters:
        meta.extend(["[CHAPTER]", f"TIMEBASE=1/{FPS}", f"START={shot['start']}",
                     f"END={shot['start'] + shot['frames']}", "title=" + shot["title"]])
    (tmp / "chapters").write_text("\n".join(meta) + "\n", encoding="utf-8")
    command = ["ffmpeg", "-loglevel", "error", "-nostdin", "-f", "rawvideo", "-pix_fmt", "bgra",
               "-s", f"{size[0]}x{size[1]}", "-framerate", str(FPS), "-i", "pipe:0"]
    if pcm:
        with wave.open(str(tmp / "track.wav"), "wb") as sound:
            sound.setparams((1, 2, SR, 0, "NONE", "not compressed"))
            sound.writeframes(pcm)
        command.extend(["-i", tmp / "track.wav"])
    metadata = "2" if pcm else "1"
    command.extend(["-f", "ffmetadata", "-i", tmp / "chapters", "-map", "0:v:0"])
    command.extend(["-map", "1:a:0", "-c:a", "aac", "-b:a", "192k"] if pcm else ["-an"])
    command.extend(["-map_chapters", metadata, "-map_metadata", metadata,
                    "-vf", "scale=out_color_matrix=bt709,format=yuv420p", "-colorspace", "bt709",
                    "-color_primaries", "bt709", "-color_trc", "bt709", "-c:v", "libx264",
                    "-crf", str(crf), "-preset", "fast", "-threads", "5", "-movflags", "+faststart", movie])
    return command


def render(args, preset, tmp):
    width = args.width if args.width is not None else preset["width"]
    height = args.height if args.height is not None else preset["height"]
    if min(width, height) <= 0 or (args.output and (width % 2 or height % 2)):
        raise ValueError("Use positive dimensions, both even for H.264")
    size = width, height
    shots, commands, pcm = timeline(poses(args.resources), preset, args.start,
                                    1 if args.still else args.frames, args.audio_dir)
    n = sum(c["frames"] for c in shots)
    env = {k: v for k, v in os.environ.items() if not k.startswith("PORTRAIT_")}
    env.update(PORTRAIT_RESOURCES=str(args.resources.resolve()), PORTRAIT_WIDTH=str(width),
               PORTRAIT_HEIGHT=str(height), PORTRAIT_APERTURE_SAMPLES=str(preset["aperture_samples"]),
               PORTRAIT_RADIUS=str(preset["pupil_radius"]))
    if preset["aperture_samples"] < 1 or not np.isfinite(preset["pupil_radius"]) or preset["pupil_radius"] < 0:
        raise ValueError("Use at least one pupil sample and a nonnegative radius")
    camera_file = tmp / "camera"
    camera_file.write_bytes(commands)
    result = tmp / ("frame.png" if args.still else "film.mp4")
    dest = args.still or args.output
    encode = None if args.still else encoder(tmp, result, shots, pcm, size, preset["crf"])
    clock = perf_counter()
    with camera_file.open("rb") as source, sp.Popen([args.app.resolve(), "--studio"], env=env,
                                                     stdin=source, stdout=sp.PIPE) as host:
        if args.still:
            from PIL import Image
            raw = host.stdout.read(width * height * 4)
            first = perf_counter()
            if len(raw) != width * height * 4:
                raise RuntimeError("Expected a BGRA frame from the renderer")
            Image.frombytes("RGBA", size, raw, "raw", "BGRA").convert("RGB").save(result)
        else:
            with sp.Popen(encode, stdin=sp.PIPE) as video:
                for i in range(n):
                    raw = host.stdout.read(width * height * 4)
                    if i == 0:
                        first = perf_counter()
                    if len(raw) != width * height * 4:
                        raise RuntimeError(f"Unexpected renderer EOF at frame {args.start+i}")
                    video.stdin.write(raw)
                video.stdin.close()
                if video.wait():
                    raise RuntimeError("Encoding failed")
        if host.stdout.read(1) or host.wait():
            raise RuntimeError("Extra pixels or nonzero renderer exit code")
    elapsed = perf_counter() - clock
    checks = {} if args.still else audit(result, shots, pcm, size)
    result.replace(dest)
    return dict(width=width, height=height, fps=FPS, start=args.start, frames=n,
                aperture_samples=preset["aperture_samples"], pupil_radius=preset["pupil_radius"],
                wall_seconds=round(elapsed, 4), mean_ms_per_frame=round(1000 * elapsed/n, 3),
                first_readback_ms=round(1000 * (first - clock), 3),
                camera_sha256=sha256(commands).hexdigest(), chapters=shots, **checks)


def self_test():
    """No model, host or media files. Check transformation, timing and trimming."""
    preset = json.loads(PRESET.read_text(encoding="utf-8"))
    if (preset["width"], preset["height"], preset["aperture_samples"], preset["pupil_radius"],
            preset["crf"]) != (1920, 1080, 3, .115, 16):
        raise ValueError("Unexpected reference preset")
    keys = np.zeros((79, 6, 10))
    keys[:, :, 6:] = 1
    # A 90 degree rotation about Z with a translated parent maps (x,y,z) to (2-y,x,z).
    keys[:, 0, 0] = 2
    keys[:, 5, 5:7] = np.sqrt(.5)
    clips = {name: (i, dict(start=0, frames=count, barks=cues))
             for i, (name, count, cues) in enumerate([("alert", 40, []), ("head_tilt", 78, []),
                                                     ("bark_double", 60, [14, 40])])}
    assets = clips, np.eye(4)[:3], keys, np.zeros((79, 2))
    chapters, cmds, _ = timeline(assets, preset, 0, None, None)
    lines = np.loadtxt(cmds.splitlines())
    np.testing.assert_allclose(lines[0], [0, 0, .52, .061, 10.3, -8.60, 0, 7.84, 0], atol=1.e-7)
    np.testing.assert_allclose(lines[-1], [1, 77.5, .23, .011, 7.70, -8.58, 0, 8.10, 1], atol=1.e-7)
    np.testing.assert_equal(lines.shape, (512, 9))
    np.testing.assert_equal([s["start"] for s in chapters], [0, 80, 236, 356])
    np.testing.assert_equal(chapters[2]["barks"], [264, 316])
    np.testing.assert_equal(lines[236:356, 1], np.arange(120)/2)
    clipped, middle, _ = timeline(assets, preset, 235, 32, None)
    np.testing.assert_equal(middle.splitlines(), cmds.splitlines()[235:267])
    np.testing.assert_equal(clipped[1]["barks"], [29])
    # A centred Hann window preserves a ramp, including the half-key at frame 21.
    keys[:, 0, 0] = np.arange(len(keys))
    first = np.loadtxt(camera(assets, preset["shots"][0]))
    np.testing.assert_allclose(first[21, 5] + 10.60 - .07 * (21/79)**2 * (3-2*21/79), 10.5, atol=1.e-7)
    print("OK: reference camera, 512 frames, smoothing, chapter boundaries, subclip and two cues")


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--resources", type=Path)
    parser.add_argument("--preset", type=Path, default=PRESET)
    parser.add_argument("--start", type=int, default=0, help="zero-based film frame")
    parser.add_argument("--frames", type=int, help="number of output video frames")
    parser.add_argument("--width", type=int)
    parser.add_argument("--height", type=int)
    parser.add_argument("--audio-dir", type=Path, help="optional folder with one 48 kHz mono WAV per clip")
    parser.add_argument("--report", type=Path, help="optional separate JSON with timing and film checks")
    choice = parser.add_mutually_exclusive_group(required=True)
    choice.add_argument("--output", type=Path, metavar="VIDEO.mp4")
    choice.add_argument("--still", type=Path, metavar="FRAME.png")
    choice.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if not args.app or not args.resources:
        parser.error("pass --app and --resources")
    if args.still and (args.audio_dir or args.frames is not None):
        parser.error("use --still with --start only, without --frames or --audio-dir")
    dest = args.still or args.output
    if dest.suffix.lower() != (".png" if args.still else ".mp4"):
        parser.error("use .png for a still and .mp4 for the film")
    if args.report and args.report.resolve() == dest.resolve():
        parser.error("choose separate paths for the film and the JSON report")
    preset = json.loads(args.preset.read_text(encoding="utf-8"))
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        report = render(args, preset, Path(tmp))
    message = json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(message + "\n", encoding="utf-8")
    print(message)


if __name__ == "__main__":
    main()
