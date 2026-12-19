#!/usr/bin/env bash
# Gera um "EP" de demonstracao 100% sintetico (tons gerados pelo ffmpeg, sem musica de ninguem), monta a ROM e tira as
# capturas de tela do player (parado e tocando) no Mesen2 sem interface. Saida: web/img/snes-parado.png e snes-tocando.png
# (256x224 ampliadas 3x sem suavizar). Uso: tools/make_showcase.sh   (depois de `make`)
set -euo pipefail
cd "$(dirname "$0")/.."
D=build/showcase; mkdir -p "$D" web/img
gen() { ffmpeg -v error -y -f lavfi -i "aevalsrc=$2:s=44100" -ac 1 -t "$3" "$D/$1.wav"; }
gen "Chiptune Sunrise" "'0.22*sin(2*PI*220*t)*(0.6+0.4*sin(2*PI*2*t))+0.18*sin(2*PI*330*t*(1+0.5*floor(mod(t*4,4))/4))+0.12*sin(2*PI*880*t)*lt(mod(t*8,1),0.5)'" 36
gen "Neon Cartridge" "'0.25*sin(2*PI*110*t)*lt(mod(t*2,1),0.8)+0.2*sin(2*PI*(440+220*floor(mod(t*8,3)))*t)*lt(mod(t*8,1),0.6)+0.08*sin(2*PI*1760*t)'" 36
gen "Pixel Rain" "'0.2*sin(2*PI*(523+130*floor(mod(t*6,5)))*t)*exp(-4*mod(t*6,1))+0.2*sin(2*PI*261*t)*(0.5+0.5*sin(2*PI*0.5*t))+0.1*sin(2*PI*2093*t)*exp(-8*mod(t*3,1))'" 36
gen "Last Save Point" "'0.22*sin(2*PI*196*t)+0.18*sin(2*PI*294*t)*(0.6+0.4*sin(2*PI*3*t))+0.15*sin(2*PI*392*t*(1+0.02*sin(2*PI*5*t)))+0.1*sin(2*PI*784*t)*lt(mod(t*4,1),0.3)'" 36
node tools/make_rom.mjs "$D/ep.sfc" "$D/Chiptune Sunrise.wav" "$D/Neon Cartridge.wav" "$D/Pixel Rain.wav" "$D/Last Save Point.wav" --pitches 0x1000,0x1000,0x1000,0x1000 >/dev/null
tools/run_mesen.sh "$D/ep.sfc" "$D/out" tools/showcase_shots.lua
for n in parado tocando; do
  ffmpeg -v error -y -i "$D/out/$n.png" -vf scale=768:672:flags=neighbor "web/img/snes-$n.png"
done
echo "capturas em web/img/"
