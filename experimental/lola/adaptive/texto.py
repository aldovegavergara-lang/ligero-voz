import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).parent))
if sys.argv[1:] != ["--vivo"]:raise PermissionError()
import vivo
