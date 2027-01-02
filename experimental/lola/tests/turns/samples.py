from pathlib import Path
import subprocess
samples=['para','no','sí','basta','detente','espera','alto','para por favor','silencio','¿Cuánto es dos más','dos?','Quiero que me cuentes','una historia de aventuras.','¿Cuál es la capital de','Chile?','Quiero saber si','mañana va a llover.','Necesito que','revises la agenda.','Cuéntame una historia de más de mil palabras.','¿Cuánto es dos más dos?','Hola, ¿cómo estás?', 'Muchas gracias.','Quiero cambiar de tema.','¿Puedes decirme','qué hora es?', '¡Ah!', 'Mmm.', 'Eh.', 'perdón', 'cuéntame un cuento']
for i,t in enumerate(samples):
 p=Path(f'web/p{i}.wav')
 if not p.exists():subprocess.run(['say','-v','Paulina','--file-format=WAVE','--data-format=LEI16@24000','-o',str(p),t],check=True)
