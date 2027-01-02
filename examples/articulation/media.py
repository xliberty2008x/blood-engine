"""Assertions on finished files. Never generates a picture or a sound."""
from fractions import Fraction
import hashlib
import json
import struct
import subprocess
import wave


def digest(data):
    return hashlib.sha256(data).hexdigest()


def probe(path):
    fields = ('stream=duration_ts,time_base,sample_rate,channels,start_pts,codec_name:'
              'packet=stream_index,pts,dts,duration,size,data_hash')
    result = subprocess.check_output(['ffprobe', '-v', 'error', '-of', 'json', '-show_entries',
                                      fields, '-show_data_hash', 'sha256', path])
    doc = json.loads(result)
    return doc['streams'], doc['packets']


def decoded(path, opts):
    return subprocess.check_output(['ffmpeg', '-v', 'error', '-xerror', '-threads', '2',
                                    '-i', path, *opts.split(), '-'])


def inspect(folder, doc):
    p = doc['profile']
    clock = p['clock']
    frames, fps, hz = (clock[k] for k in ('frames', 'fps', 'rate'))
    length = Fraction(frames, fps)
    movie = folder / 'out.mp4'
    film = folder / 'film/Eye.mp4'
    streams, packets = probe(movie)
    assert [s['codec_name'] for s in streams] == ['h264', 'alac']
    for s in streams:
        assert s['start_pts'] == 0 and s['duration_ts'] * Fraction(s['time_base']) == length
    assert int(streams[1]['sample_rate']) == hz and streams[1]['channels'] == 2
    video, audio = ([x for x in packets if x['stream_index'] == i] for i in (0, 1))
    assert sorted(x['pts'] * Fraction(streams[0]['time_base']) for x in video) == [
        Fraction(i, fps) for i in range(frames)]
    sample = 0
    for a in audio:
        assert Fraction(streams[1]['time_base']) * a['pts'] == Fraction(sample, hz)
        sample += a['duration']
    assert sample == length * hz
    hashes = [x['data_hash'] for x in video]
    assert hashes == [x['data_hash'] for x in probe(film)[1]]

    rgb = '-map 0:v:0 -fps_mode passthrough -pix_fmt rgb24 -f rawvideo'
    data = decoded(movie, rgb)
    render = doc['scene']['render']
    assert len(data) == frames * render['width'] * render['height'] * 3
    assert data == decoded(film, rgb)
    pngs = [digest(x.read_bytes()) for x in sorted((folder / 'film/Eye').glob('*.png'))]
    assert len(pngs) == len(set(pngs)) == frames
    # The same pixels: the two commands compress their files differently.
    assert decoded(folder / 'still/Eye.png', rgb) == decoded(folder / 'film/Eye/00006.png', rgb)

    pcm = decoded(movie, '-map 0:a:0 -f s16le -c:a pcm_s16le')
    with wave.open(str(folder / 'mix.wav')) as wav:
        assert wav.getparams()[:4] == (2, 2, hz, sample)
        assert pcm == wav.readframes(sample)
    # The three isolated impulses have a single strongest stereo sample each.
    signal = [max(abs(l), abs(r)) for l, r in struct.iter_unpack('<hh', pcm)]
    peaks = [i for i, v in enumerate(signal) if v and i and i + 1 < len(signal)
             and signal[i - 1] < v > signal[i + 1]]
    assert peaks == [c['mark']['event'] for c in p['cues']]
    assert sorted(round(c['strides'][0]['land'] * hz) for c in p['contacts']) == peaks[::2]
    assert all(i * fps % hz == 0 for i in peaks)
    return dict(video_frames=frames, stereo_samples=sample, decoded_peaks=peaks,
                png_sha256=pngs, rgb_sha256=digest(data), pcm_sha256=digest(pcm),
                avc_packets_sha256=digest(''.join(hashes).encode()), pts_exact=True,
                unchanged_video=True, unchanged_mix=True, same_still=True)
