import plistlib,os,shutil,subprocess,sys
from pathlib import Path
os.umask(0o077)
kind=sys.argv[1]
if kind not in ("probe","candidate"):
    raise ValueError("Unknown bundle")
test=kind=="probe"
bundle=Path("out/LolaTest.app" if test else "out/Lola.app")
bundle.mkdir(mode=0o700)
info={'CFBundleExecutable':'Lola','CFBundleIdentifier':'local.lola.unified'+('.tests' if test else ''),'CFBundleName':'LolaTest' if test else 'Lola','CFBundleDisplayName':'LolaTest' if test else 'Lola','CFBundleShortVersionString':'1.6','CFBundleVersion':'16','CFBundlePackageType':'APPL','NSHighResolutionCapable':True,'LSMinimumSystemVersion':'14.4','NSMicrophoneUsageDescription':'Lola escucha tu voz al elegir Personal, Codex o Dictado. En Reuniones puedes añadir tu micrófono de forma opcional.','NSAudioCaptureUsageDescription':'Analizar el sonido de la aplicación elegida en Reuniones. Solo si activas Codex se comparten avisos en texto.','NSScreenCaptureUsageDescription':'Analizar el audio de la aplicación seleccionada sin guardar audio ni vídeo.'}
dest=bundle/'Contents'
for sub in ('Helpers','MacOS','Resources'):(dest/sub).mkdir(exist_ok=True,parents=True)
(dest/'Info.plist').write_bytes(plistlib.dumps(info))
for name,source in [('Helpers/Recognizer','out/Recognizer'),('Helpers/Engine','out/Engine'),('Resources/vad.bin','out/vad.bin'),('MacOS/Lola','out/Lola')]:
 p=dest/name
 shutil.copyfile(source,p)
 p.chmod(0o600 if name.startswith('Resources') else 0o700)
subprocess.run(['codesign','-s','-','-f','--options','runtime','--entitlements','src/mic.plist',bundle],check=True)
subprocess.run(['codesign','--verify','--deep','--strict',bundle],check=True)
