#!/bin/sh
# Builds vassy-explainer.mp4 from the rendered frames and the two ElevenLabs files.
#   audio/vo.mp3     voiceover (see README: script, voice, model)
#   audio/music.mp3  music bed (see README: prompt)
# Neither audio file is in the repo; generate them again or take them from your ElevenLabs history.
set -e
cd "$(dirname "$0")"
A=audio

# 1. Picture: 30 fps frames from render.mjs to H.264.
ffmpeg -hide_banner -loglevel error -y -framerate 30 -i frames/f%04d.jpg \
  -c:v libx264 -preset slow -crf 16 -pix_fmt yuv420p -r 30 -t 27.4 picture.mp4

# 2. Voiceover cut into its six lines (cut points are the pauses in this take;
#    a new take needs new ones: ffmpeg -i audio/vo.mp3 -af silencedetect=noise=-35dB:d=0.25 -f null -).
cut() { ffmpeg -hide_banner -loglevel error -y -i $A/vo.mp3 -ss $2 -to $3 -ar 44100 -ac 2 $A/$1.wav; }
cut l1 0 2.80; cut l2 2.80 5.47; cut l3 5.47 9.10; cut l4 9.10 13.90; cut l5 13.90 17.82; cut l6 17.82 22.96

# 3. Small sound effects: key click (white noise burst) and a soft chime (G6 sine).
ffmpeg -hide_banner -loglevel error -y -f lavfi -t 0.04 -i "anoisesrc=c=white:a=0.6:r=44100" \
  -af "highpass=f=1800,lowpass=f=6000,afade=t=out:d=0.04,volume=0.5" -ac 2 $A/click.wav
ffmpeg -hide_banner -loglevel error -y -f lavfi -t 0.6 -i "sine=f=1568:sample_rate=44100" \
  -af "afade=t=out:d=0.6,volume=0.06" -ac 2 $A/chime.wav

# 4. Mix: each line starts with its scene, music at 20 %, clicks on the ⌘1 presses, chime when the card lands.
ffmpeg -hide_banner -loglevel error -y -i $A/l1.wav -i $A/l2.wav -i $A/l3.wav -i $A/l4.wav -i $A/l5.wav -i $A/l6.wav \
  -i $A/music.mp3 -i $A/click.wav -i $A/click.wav -i $A/click.wav -i $A/chime.wav -filter_complex "
[0:a]adelay=500:all=1[a1];[1:a]adelay=3840:all=1[a2];[2:a]adelay=7460:all=1[a3];
[3:a]adelay=11570:all=1[a4];[4:a]adelay=16800:all=1[a5];[5:a]adelay=21600:all=1[a6];
[6:a]aresample=44100,aformat=channel_layouts=stereo,volume=0.2,afade=t=in:d=0.3,afade=t=out:st=25.4:d=2.0[mu];
[7:a]adelay=17300:all=1[c1];[8:a]adelay=19300:all=1[c2];[9:a]adelay=19800:all=1[c3];[10:a]adelay=14900:all=1[ch];
[a1][a2][a3][a4][a5][a6]amix=inputs=6:normalize=0:duration=longest,volume=1.5[vo];
[vo][mu][c1][c2][c3][ch]amix=inputs=6:normalize=0:duration=longest,alimiter=limit=0.9,apad=whole_dur=27.4,atrim=0:27.4,volume=3.5dB,alimiter=limit=0.9[out]" \
  -map "[out]" -ar 44100 $A/mix.wav

# 5. Picture + sound.
ffmpeg -hide_banner -loglevel error -y -i picture.mp4 -i $A/mix.wav -map 0:v -map 1:a \
  -c:v copy -c:a aac -b:a 192k -movflags +faststart vassy-explainer.mp4

# 6. Website cut (site/demo.mp4, demo.webm, demo-poster.webp): 720p, no sound.
mkdir -p web
ffmpeg -v error -y -ss 2.4 -i vassy-explainer.mp4 -frames:v 1 -vf scale=1280:-2 web/poster.png
cwebp -quiet -q 80 web/poster.png -o web/demo-poster.webp
ffmpeg -v error -y -i vassy-explainer.mp4 -an -vf scale=1280:-2 -c:v libx264 -preset veryslow -crf 28 \
  -pix_fmt yuv420p -profile:v high -movflags +faststart web/demo.mp4
ffmpeg -v error -y -i vassy-explainer.mp4 -an -vf scale=1280:-2 -c:v libvpx-vp9 -b:v 0 -crf 40 \
  -row-mt 1 -deadline good -cpu-used 2 web/demo.webm
ls -la vassy-explainer.mp4 web
