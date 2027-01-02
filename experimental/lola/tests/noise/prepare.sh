set -eu
umask 077
mkdir web
python3.12 -IB tests/noise/noise.py
for line in 'dos|¿Cuánto es dos más dos?' 'tres|¿Cuánto es tres más cinco?' 'stop|Lola, para por favor.' 'cuento|Cuéntame una historia de aventuras en la montaña.' 'cinco|¿Cuánto es cinco más seis?' 'wait|Basta.' 'cmd|Para.'; do
 name=${line%%|*}
 test -f web/$name.wav || say -v "${VOICE:-Paulina}" --file-format=WAVE --data-format=LEI16@24000 -o web/$name.wav "${line#*|}"
done
say -v "${VOICE:-Paulina}" -r 155 --file-format=WAVE --data-format=LEI16@24000 -o web/slow.wav '¿Cuánto es dos más dos?'
