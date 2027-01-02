#!/bin/bash
# Prints the pictures and small copies of the videos into the job's log.
cd /tmp/out; command -v ffmpeg >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install ffmpeg >/dev/null 2>&1
emit() { echo "@@FILE $1"; base64 -i "$2" | tr -d '\n' | fold -w 3000; echo; echo "@@END"; }
for p in */*.png; do sips -Z 1100 -s format jpeg -s formatOptions 70 "$p" --out /tmp/e.jpg >/dev/null && emit "${p%.png}.jpg" /tmp/e.jpg; done
for v in */video.mp4; do case $v in 4*) continue;; esac; ffmpeg -v error -y -i "$v" -vf "fps=30,scale=300:-2" -c:v libx264 -crf 30 -preset slow -an /tmp/e.mp4 && emit "$v" /tmp/e.mp4; done
for l in */app.log */*.txt; do tail -c 150000 "$l" | gzip -9 > /tmp/e.gz; emit "$l.gz" /tmp/e.gz; done
gzip -9c stub.log > /tmp/e.gz; emit stub.log.gz /tmp/e.gz; for c in Cascade*; do [ -f "$c" ] && { gzip -9c "$c" > /tmp/e.gz; emit "$c.gz" /tmp/e.gz; }; done; true
