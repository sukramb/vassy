# Spot: "You are the slow part"

A 16.5-second motion spot for X, in the style of the playable start of vassy.app. Made on
25 December 2026. The finished videos are not in the repo; this folder makes them again.

| File         | What it is                                                                    |
| ------------ | ----------------------------------------------------------------------------- |
| `spot.html`  | The whole spot as one page. `?fmt=wide` is 16:9, without it 1:1. Add `#play` to watch it. |
| `sound.py`   | Music and effects, synthesised. No samples, so nothing to license.            |
| `render.mjs` | Draws every frame with headless Chromium at 60 fps and encodes the video.     |

Everything sits on a beat of half a second (120 bpm). The times are listed twice, at the top
of the script in `spot.html` and in `sound.py`; change them together.

| Start  | On screen                                                             |
| ------ | --------------------------------------------------------------------- |
| 0.0 s  | "Your agents *are fast.*" over scrolling logs                         |
| 2.0 s  | One agent stops per beat, the background heats up                     |
| 4.0 s  | "You are *the slow part.*" and a clock that keeps counting            |
| 7.0 s  | The notch falls over the whole screen. "Meet *Vassy.*"                |
| 8.0 s  | "One *question.*", then "One *key.*": four answers with ⌘1            |
| 11.6 s | "Four agents *unblocked.*"                                            |
| 13.5 s | End card with vassy.app                                               |

The spot works without sound, because X plays videos muted until someone taps them.

## Building it again

Needs Node, `playwright` with Chromium, Python with `numpy`, and ffmpeg.

```sh
cd brand/video/slow-part
python3 sound.py
node render.mjs check square 0.5,3.7,6.5    # a few stills first
node render.mjs frames square               # vassy-slow-part-square.mp4
node render.mjs frames wide                 # vassy-slow-part-wide.mp4
```
