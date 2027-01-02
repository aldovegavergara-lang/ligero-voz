import sys
from pathlib import Path
sys.path.insert(0,str(Path('personal').resolve()))
from extension import length,count
from loopguard import Guard
cases=[
 ('Cuéntame una historia de más de mil palabras.',1001),
 ('Cuéntame una historia de más de 1.000 palabras.',1001),
 ('Escribe una historia de 1,500 palabras.',1500),
 ('Narra un cuento de al menos mil palabras.',1000),
 ('Escribe un relato de mil y una palabras.',1001),
 ('Redacta una respuesta de mil quinientas palabras.',1500),
 ('Escríbeme una historia de dos mil palabras.',2000),
 ('Quiero una historia de menos de mil palabras',0),
 ('Cuéntame un cuento de no más de mil palabras.',0),
 ('Cuéntame un cuento de máximo mil palabras.',0),
 ('Escribe hasta 200 palabras.',0),
 ('Dame una explicación de tres mil palabras.',3000),
 ('¿Cuánto tarda leer mil palabras?',0),
 ('Cuéntame una historia.',0),('¿Cuánto es dos más dos?',0),
 ('Haz un resumen de quinientas palabras',500),
 ('Narra un relato de más de 2 500 palabras',2501),
 ('Quiero un relato de cien palabras',100)]
for case,n in cases:assert length(case)==n,(case,length(case),n)
assert Guard('Cuéntame una historia').loop('La luna brillaba. '*5)
assert Guard('Cuéntame una historia').reject('Cuéntame una historia.')
assert not Guard('Cuéntame una historia').reject('Un día, bajo la lluvia, Ana encontró un barco de papel.')
print('PASS',len(cases),'lengths and 3 guard checks')
