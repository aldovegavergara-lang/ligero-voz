"""Prueba local de las reglas de Ligero. No carga modelos ni procesa audio."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "app"))
from operaciones import calcular, recordar


def main():
    memory = {}
    if sys.stdin.isatty():
        print("Ligero · reglas en español · /salir para terminar")
    for _ in range(24):
        text = sys.stdin.readline(514)
        if not text or text.strip() == "/salir":
            return
        if len(text.rstrip("\n")) > 512:
            raise SystemExit("Máximo de 512 caracteres por turno.")
        if text.strip():
            response = calcular(text.strip()) or recordar(text.strip(), memory)
            print(response or "Fuera del alcance de esta demo.", flush=True)


if __name__ == "__main__":
    main()
