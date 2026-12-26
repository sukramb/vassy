# Spot: "Clear them in a minute"

A 16.5-second motion spot for X, in the style of the hero of vassy.app. Made on
26 December 2026. The finished videos are not in the repo; this folder makes them again.

| File         | What it is                                                                    |
| ------------ | ----------------------------------------------------------------------------- |
| `spot.html`  | The whole spot as one page. `?fmt=wide` is 16:9, without it 1:1. Add `#play` to watch it. |
| `sound.py`   | Music and effects, synthesised. No samples, so nothing to license.            |
| `render.mjs` | Draws every frame with headless Chromium at 60 fps and encodes the video.     |

Everything sits on a beat of half a second (120 bpm). The times are listed twice, at the top
of the script in `spot.html` and in `sound.py`; change them together.

| Start  | On screen                                                                  |
| ------ | -------------------------------------------------------------------------- |
| 0.0 s  | "Four sessions *are working.*" Four terminals run, the notch counts them   |
| 2.0 s  | One session stops per beat                                                 |
| 4.0 s  | "Four sessions are waiting on you." The waiting times climb to 14 minutes  |
| 7.0 s  | "Clear them *in a minute.*" The notch opens with the first recommendation  |
| 9.5 s  | Four clicks, and every answer flies into its terminal                      |
| 11.6 s | "All four are *back to work.*"                                             |
| 13.5 s | End card with vassy.app                                                    |

The spot works without sound, because X plays videos muted until someone taps them.

## Building it again

Needs Node, `playwright` with Chromium, Python with `numpy`, and ffmpeg.

```sh
cd brand/video/notch
python3 sound.py
node render.mjs check square 0,3.1,9.4      # a few stills first
node render.mjs frames square               # vassy-notch-square.mp4
node render.mjs frames wide                 # vassy-notch-wide.mp4
```
