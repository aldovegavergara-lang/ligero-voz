"""Cálculo y datos explícitos del diálogo. Solo se muta el estado del turno candidato."""

import re, operator
from num2words import num2words

values = {num2words(i): i for i in range(101)}
values.update(una=1, un=1)
ops = {
    "por": operator.mul,
    "x": operator.mul,
    "más": operator.add,
    "mas": operator.add,
    "menos": operator.sub,
    "+": operator.add,
    "-": operator.sub,
    "×": operator.mul,
}
missing = "No me lo dijiste."


def number(w):
    return int(w) if re.fullmatch("[0-9]{1,4}", w) else values.get(w)


def clock(minutes):
    h, m = divmod(minutes % 1440, 60)
    hour = "la una" if h == 1 else "las " + num2words(h)
    return hour + (" y " + num2words(m) if m else "")


# Probar primero los minutos compuestos. Una conjunción puede iniciar otra frase.
minute_words = "|".join(sorted(values, key=len, reverse=True))
time_re = re.compile(
    r"\ba las? (\w+)\b(?:(?:[:]| y )(media|cuarto|[0-9]+|"
    + minute_words
    + r")\b)?(?!:)(?: de la (mañana|tarde|noche))?"
)


def time_value(text):
    match = time_re.search(text)
    if not match:
        return
    h, m, period = match.groups()
    h, m = number(h), {"media": 30, "cuarto": 15}.get(m, number(m or "0"))
    if h is None or h > 23 or m is None or m > 59:
        return
    if period:
        if not 1 <= h <= 12:
            return
        h = h % 12 + (0 if period == "mañana" else 12)
    return 60 * h + m


def calcular(text):
    t = " ".join(text.lower().replace("¿", "").strip("¡.?! ").split())
    trip = re.search(r"\b(?:viajo|tardo|demoro|dura) (.+?)(?:,| a qu[eé] hora|$)", t)
    if trip and re.search(r"\b(?:hora|horas|minutos)\b", trip[1]):
        start = time_value(t[: trip.start()].removesuffix(" y "))
        duration = trip[1].strip()
        if start is None:
            return missing
        if duration == "media hora":
            delta = 30
        elif duration == "un cuarto de hora":
            delta = 15
        else:
            unit = re.fullmatch(r"(.+?) (horas?|minutos?)( y media)?", duration)
            if not unit or number(unit[1]) is None:
                return "No pude calcular la duración."
            delta = number(unit[1]) * (60 if unit[2].startswith("hora") else 1) + (
                30 if unit[3] else 0
            )
        return "A " + clock(start + delta) + "."
    t = re.sub(r"^(?:una duda,? )?(?:cu[aá]nto (?:es|da|son)|calcula) +", "", t)
    t = re.sub(r"(?<=\d)([x×+-])(?=\d)", r" \1 ", t)
    for op, func in ops.items():
        parts = t.split(" " + op + " ")
        if len(parts) != 2:
            continue
        a, b = map(number, parts)
        if a is not None and b is not None:
            return num2words(func(a, b)).capitalize() + "."


day_re = re.compile(r"\b(lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo)\b")
topic_re = re.compile(
    r"\b(?:un|una|el|la|al) (paseo|viaje|reunión|fiesta|cita|salida|evento|clase|partido|cena|almuerzo|visita|excursión|concierto)\b"
)
place_re = re.compile(
    r"\b(en el|en la|a la|al) ([a-záéíóúñü ]+?)(?= el (?:lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo)| a las? |[.,;]|$)"
)


def recordar(text, state):
    t = " ".join(text.lower().split()).replace("mejora las ", "mejor a las ")
    topic = topic_re.search(t)
    key = topic[1] if topic else state.get("_active", "")
    facts = state.get(key, {})
    when = bool(re.search(r"\b(?:qu[eé] d[ií]a|cu[aá]ndo|qu[eé] fecha)\b", t))
    where = bool(re.search(r"\b(?:d[oó]nde|qu[eé] lugar)\b", t))
    hour = bool(re.search(r"\bqu[eé] hora\b", t))
    if when or where or hour:
        if not topic and re.search(r"\b(?:hoy|ahora|actualmente|en este momento)\b", t):
            return missing
        if (
            (when and not facts.get("day"))
            or (where and not facts.get("place"))
            or (hour and "time" not in facts)
        ):
            return missing
        parts = []
        if when:
            parts.append(("vamos el " if "vamos" in t and not where else "el ") + facts["day"])
        if hour:
            parts.append(("salimos a " if "salimos" in t else "a ") + clock(facts["time"]))
        if where:
            parts.append(facts["place"])
        if "con qui" in t:
            return  # Pregunta compuesta. Dejar completar al modelo.
        return " ".join(parts).capitalize() + "."
    assigned = re.fullmatch(
        r"(?:(?:espera|al final|mejor|entonces)[, ]+)*(?:(no|nunca) )?(la|lo|las|los) llevo yo[.!]?",
        t,
    )
    if assigned:
        denial, pronoun = assigned.groups()
        return "Ya, " + ((denial + " ") if denial else "") + pronoun + " llevas tú."
    if "?" in t or "¿" in t or t.startswith(("si ", "no sé ", "quizás ")):
        return
    days = day_re.findall(t)
    place = next((m for m in place_re.finditer(t) if time_value(m[0]) is None), None)
    hour = time_value(t)
    if not (topic or days or place or hour is not None):
        return
    state["_active"] = key
    facts = state.setdefault(key, {})
    if days:
        if len(days) == 1 and not re.search(r"\bno (?:es |será )?el ", t):
            facts["day"] = days[0]
        else:
            facts.pop("day", None)
    if (
        place
        and place[2] != "una"
        and not topic_re.fullmatch(place[0])
        and not place[0].startswith(
            ("al final", "al principio", "en la mañana", "en la tarde", "en la noche")
        )
    ):
        facts["place"] = place[0]
    if hour is not None:
        if re.search(r"\bno (?:es |será |salimos |vamos )?a las? ", t):
            if facts.get("time") == hour:
                facts.pop("time")
        else:
            facts["time"] = hour
    if (
        days
        and facts.get("day")
        and not place
        and re.search(r"\b(?:corrección|mejor|perdón)\b", t)
    ):
        return "Ya, entonces el " + facts["day"] + "."
    if topic and days and facts.get("day"):
        return (
            "Entendido, " + topic[0] + " es el " + facts["day"] + "."
            if topic[0].startswith(("el ", "la "))
            else "Entendido, el " + facts["day"] + "."
        )
    if hour is not None and facts.get("time") == hour and not t.startswith("si "):
        return "Ya, " + clock(hour) + "."
