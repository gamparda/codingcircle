#!/usr/bin/env python3
"""Make a 16-bit WAV louder without clipping: a gain, then a look-ahead peak limiter at -1 dB.

    python tools/boost_wav.py in.wav out.wav 6      # +6 dB
"""
import array
import sys
import wave

CEILING = 10 ** (-1.0 / 20.0)


def boost(samples: array.array, channels: int, rate: int, gain_db: float) -> array.array:
    gain = 10 ** (gain_db / 20.0)
    frames = len(samples) // channels
    look = max(1, rate * 3 // 1000)
    release = 1.0 / (rate * 0.06)
    need = []
    for i in range(frames):
        peak = max(abs(samples[i * channels + c]) for c in range(channels)) / 32768.0 * gain
        need.append(min(1.0, CEILING / peak) if peak > 0 else 1.0)
    # Each peak pulls the gain down over the 3 ms before it, and lets go over about 60 ms.
    for i in range(frames - 2, -1, -1):
        need[i] = min(need[i], need[i + 1] + 1.0 / look)
    level = 1.0
    out = array.array("h")
    for i in range(frames):
        level = min(need[i], level + (1.0 - level) * release)
        for c in range(channels):
            out.append(round(samples[i * channels + c] * gain * level))
    return out


def main() -> None:
    source, target, gain_db = sys.argv[1], sys.argv[2], float(sys.argv[3])
    with wave.open(source, "rb") as wav:
        params = wav.getparams()
        if params.sampwidth != 2:
            raise SystemExit("only 16-bit WAV files are supported")
        samples = array.array("h", wav.readframes(params.nframes))
    with wave.open(target, "wb") as wav:
        wav.setparams(params)
        wav.writeframes(boost(samples, params.nchannels, params.framerate, gain_db).tobytes())


if __name__ == "__main__":
    main()
