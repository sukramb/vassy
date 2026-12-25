# Explainer clip

The 27-second clip posted on X; the website cut without sound is `site/demo.mp4`. A newer,
faster spot is in [`slow-part/`](slow-part/). Made on 27 November 2026. The finished video is not in the repo;
this folder holds how it was made, so a new version can follow the same recipe.

| File          | What it is                                                                  |
| ------------- | --------------------------------------------------------------------------- |
| `clip.html`   | The whole clip as one HTML page: six scenes, CSS animations, brand fonts.   |
| `render.mjs`  | Steps through the page with headless Chrome and saves 822 frames at 1080p.  |
| `mix.sh`      | Voiceover, music and sound effects mixed onto the frames; website cut too.  |

The storyboard is the artifact "Vassy Storyboard: Explainer Clip" on claude.ai.

## Scenes

| Start  | Scene     | On screen                                                       |
| ------ | --------- | --------------------------------------------------------------- |
| 0.0 s  | Wait      | Four agent cards, each idle with a question. "Four agents."     |
| 3.6 s  | Hunt      | Scrolling terminal tabs. "Which one needed *what* again?"       |
| 6.9 s  | Meet      | Menu bar, app icon. "Meet *Vassy.*"                             |
| 11.2 s | Card      | The queue card with question and recommendation.                |
| 16.6 s | Answer    | ⌘1, the reply lands in the terminal tab, next card is up.       |
| 21.4 s | End       | "Queue *cleared.*" with the wordmark and vassy.app.             |

`clip.html` exposes `window.seek(t)`, so any moment can be looked at in a browser.

## Voiceover

Tone: warm, relaxed, talking to one developer, not selling. Short lines, a pause after
each, the brand name said plainly. This take was the one we kept.

- **Service:** ElevenLabs, model `eleven_v4`
- **Voice:** "Nicole – Warm Conversational & Friendly" (`54FMJGnzgRE67pxXGHg4`)
- **Text, with the tags exactly as sent:**

```
[warm, friendly, relaxed, with a smile] Four agents. All waiting on you.

[pause] And which one needed what, again?

[pause] [brighter] Meet Vassy. One queue, right in your menu bar.

[pause] Every waiting session, boiled down to one question, with a recommendation.

[pause] Answer with one key. Vassy types it into the right tab.

[pause] [satisfied] Queue cleared. Vassy. Free and open source, at vassy dot app.
```

A first take with a calmer male narrator voice (`DtQLDxHbTiQTpVVanTy1`, same text without
the mood tags) came across as unfriendly and was dropped. The fix was a warmer voice plus
the mood tags in brackets.

## Music

ElevenLabs music, model `eleven_music_v2_5`, mixed at 20 % under the voice:

> 30 second instrumental background bed for a calm software product explainer. No vocals.
> First 7 seconds: sparse, slightly tense, a low pulsing synth and soft ticking, unresolved.
> Then it opens up into a warm, light, optimistic groove: soft marimba or plucked synth,
> gentle kick, airy pads, about 100 bpm. Ends with a clean resolving chord and a short tail.
> Minimal, modern, understated so a voiceover sits on top.

## Building it again

Needs Node, Google Chrome, ffmpeg and `cwebp` (`brew install ffmpeg webp`).

```sh
cd brand/video
npm install
node render.mjs check 1,5.5,13,18.6    # a few stills to check first
node render.mjs frames                 # all frames, a few minutes
# put the voiceover in audio/vo.mp3 and the music in audio/music.mp3
./mix.sh                               # vassy-explainer.mp4 and web/
```

With a new voiceover take the line timings shift: find the pauses with the command in
`mix.sh` and update the cut points there. If a line gets longer, the scene starts in
`render.mjs` (`T`) and the animation delays in `clip.html` (`--d`) move with it.

Frames, audio and the finished video are ignored by git (`.gitignore`); keep the
finished clip in iCloud.
