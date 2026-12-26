# Makes sound.wav for the spot: everything is synthesised here, so there is nothing to license.
# One beat is half a second (120 bpm); the times are the ones in spot.html.
import sys, wave
import numpy as np
SR, LEN = 48000, 16.5
STOP, SLAM, PEEK, DROP, OPEN, PRESS, END = [2, 2.5, 3, 3.5], 4, 6.5, 7, 8, [9.5, 10.5, 11, 11.5], 13.5
mix = np.zeros((int(SR * (LEN + 2)), 2)); rng = np.random.default_rng(7)
T = lambda d: np.arange(int(SR * d)) / SR
def put(x, at, gain=1.0, pan=0.0):
    i = int(at * SR); n = min(len(x), len(mix) - i)
    mix[i:i + n, 0] += x[:n] * gain * np.cos((pan + 1) * np.pi / 4) * 1.41; mix[i:i + n, 1] += x[:n] * gain * np.sin((pan + 1) * np.pi / 4) * 1.41
def band(x, lo, hi):
    f = np.fft.rfft(x); q = np.fft.rfftfreq(len(x), 1 / SR); f *= 1 / (1 + (lo / np.maximum(q, 1)) ** 4) / (1 + (q / hi) ** 4); return np.fft.irfft(f, len(x))
def kick(top=150, low=46, d=.42, drop=26): t = T(d); return np.tanh(1.7 * np.sin(2 * np.pi * np.cumsum(low + (top - low) * np.exp(-t * drop)) / SR) * np.exp(-t * 7))
def noise(d, lo, hi, decay): return band(rng.standard_normal(int(SR * d)), lo, hi) * np.exp(-T(d) * decay)
def pluck(f, d=.9, bright=5): t = T(d); return sum(np.sin(2 * np.pi * f * k * t) * np.exp(-t * (4 + k * bright)) / k for k in range(1, 7)) * np.minimum(1, t * 900)
def pad(fs, d, a=.15, r=.8, cut=1800):
    t = T(d); x = sum(np.sign(np.sin(2 * np.pi * f * m * t + p)) for f in fs for m, p in ((.997, 0), (1.003, 1.3))) / len(fs) / 2
    return band(x, 60, cut) * np.minimum(1, t / a) * np.minimum(1, (d - t) / r)
def key(g=1): return np.concatenate([noise(.05, 1500, 7000, 90) * .9 * g + 0, np.zeros(int(SR * .045)), noise(.05, 2500, 9000, 120) * .45 * g])
hz = lambda n: 440 * 2 ** ((n - 69) / 12)

# 1 fast: a groove with a sixteenth arpeggio and typing, which runs down like a tape
for b in np.arange(0, 1.75, .5): put(kick(), b, .8)
for i, b in enumerate(np.arange(0, 1.8, .125)):
    k = max(0, b - 1.4); put(pluck(hz([45, 57, 60, 64, 57, 67, 64, 60][i % 8] - k * 22), .3, 6), b, .26, (-1) ** i * .4)
    put(noise(.03, 6000, 14000, 130), b, .2 if i % 4 == 2 else .1)
for b in np.cumsum(rng.uniform(.03, .075, 34)): put(noise(.02, 2500, 8000, 220), min(b, 1.75), .28, rng.uniform(-.7, .7))
# 2 every agent that stops lands one step lower and heavier, over a drone that thickens
for i, b in enumerate(STOP):
    put(kick(170, 44 - i * 2, .5), b, .85); put(noise(.18, 300, 2600, 22), b, .35)
    for n in (57 - i * 2, 58 - i * 2): put(pluck(hz(n), .5, 3), b, .3)
put(pad([hz(33), hz(45), hz(46)], 2.0, 1.4, .05, 500), 2, .3)
# 3 the slam, then only a clock that gets slower
put(kick(190, 36, 1.1, 18), SLAM, 1.15); put(noise(.7, 80, 1600, 7), SLAM, .7); put(pad([hz(33), hz(39), hz(45)], 2.4, .01, 2.0, 700), SLAM, .5)
b, gap = 4.5, .16
while b < 6.45: put(pluck(1250 if gap < .3 else 940, .09, 26), b, .3); put(noise(.02, 3000, 9000, 200), b, .22); b += gap; gap *= 1.24
put(kick(100, 60, .16), PEEK, .5)
u = T(.48); put(band(rng.standard_normal(len(u)), 400, 5000) * (u / .48) ** 3, DROP - .48, .4)
# 4 the notch falls over the screen
put(kick(160, 32, 1.4, 12), DROP, 1.2); put(noise(1.1, 60, 1200, 5), DROP, .55)
put(pad([hz(45), hz(52), hz(57), hz(61)], 1.15, .04, .3, 1400), DROP, .3)
# 5 the groove is back, in major, and every key press adds a note of the chord
put(noise(.25, 800, 6000, 16), OPEN, .25)
for b in np.arange(OPEN, END, .5): put(kick(), b, .62)
for b in np.arange(OPEN + .25, END, .5): put(noise(.05, 7000, 15000, 60), b, .22)
for b in np.arange(OPEN + .5, END, 1): put(noise(.16, 1100, 7000, 26), b, .24)
for i, b in enumerate(np.arange(OPEN, END, .25)): put(pluck(hz([45, 45, 57, 45, 42, 42, 54, 42, 38, 38, 50, 38, 40, 40, 52, 40][i % 16]), .28, 4), b, .3)
for i, b in enumerate(PRESS):
    put(key(), b - .03, 1.0); put(noise(.22, 900, 5000, 12) * np.minimum(1, T(.22) * 30), b, .16)
    for j, n in enumerate([69, 73, 76, 81][:i + 1]): put(pluck(hz(n), 1.3, 2.2), b + .2, .2 if j == i else .1, (j - 1.5) * .3)
put(pad([hz(57), hz(61), hz(64), hz(69)], 2.1, .1, .5, 2200), PRESS[3] + .1, .3)
for i, n in enumerate([81, 85, 88, 93, 88, 85, 81, 76]): put(pluck(hz(n), .8, 3), PRESS[3] + .5 + i * .125, .11, (-1) ** i * .5)
# 6 end card: one last fall and a chord that rings out
put(kick(160, 32, 1.4, 12), END, 1.0); put(noise(.9, 60, 1500, 6), END, .4)
put(pad([hz(45), hz(52), hz(57), hz(61), hz(64)], 3.0, .03, 2.2, 1500), END, .32)
for i, n in enumerate([69, 73, 76, 81]): put(pluck(hz(n), 2.2, 1.6), END + .35 + i * .09, .2, (i - 1.5) * .35)

x = mix[:int(SR * LEN)]; wet = np.zeros_like(x)            # a small room
for d, g in ((.031, .16), (.047, .13), (.071, .1), (.113, .07), (.167, .05)): n = int(SR * d); wet[n:] += x[:-n, ::-1] * g
x = np.tanh((x + wet) * .95); x[-int(SR * .3):] *= np.linspace(1, 0, int(SR * .3))[:, None]; x *= .84 / np.abs(x).max()
with wave.open(sys.argv[1] if len(sys.argv) > 1 else 'sound.wav', 'wb') as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x * 32767).astype('<i2').tobytes())
