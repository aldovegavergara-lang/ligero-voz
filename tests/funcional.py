"""Criterio nuevo explícito. Las huellas históricas se conservan por separado."""

import re


def verificar(rows):
    checks = [
        "sábado",
        "paula",
        "domingo",
        "domingo",
        "parís",
        "paula",
        "domingo playa",
        "no",
        "diez",
        "once",
        "once",
        "pan queso",
        "manzanas",
        "jamón",
        "pan jamón manzanas",
        "cincuenta seis",
        "once paula",
        "paula sombrilla",
        "paula",
        "tú|llevas",
        "tú|llevas",
        "no",
        "tren",
        "domingo once tren playa paula pan jamón manzanas sombrilla",
    ]
    bad = []
    assert len(rows) == len(checks)
    for i, (row, terms) in enumerate(zip(rows, checks), 1):
        s = row["synthetic"].lower()
        assert row["turn"] == i
        if (
            (i in (20, 21) and re.search(r"\b(no|nunca|yo|paula)\b", s))
            or not all(re.search(r"\b(?:" + term + r")\b", s) for term in terms.split())
            or (i in (15, 24) and "queso" in s)
            or (i in (4, 7, 24) and "sábado" in s)
            or (i in (11, 17, 24) and "diez" in s)
        ):
            bad.append(i)
    return bad
