"""Regresión local de memoria y cálculo. Ejecutar con python3 -B -S tests/test_reglas.py."""

from pathlib import Path
import sys, unittest

root = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(root / "app")]
from operaciones import calcular, recordar, missing


class Reglas(unittest.TestCase):
    def setUp(self):
        self.state = {}

    def turno(self, t):
        return calcular(t) or recordar(t, self.state)

    def test_sujeto(self):
        self.assertEqual(self.turno("Espera, al final la llevo yo."), "Ya, la llevas tú.")
        self.assertEqual(self.turno("No la llevo yo."), "Ya, no la llevas tú.")
        self.assertIsNone(self.turno("¿La llevo yo?"))

    def test_hora_y_lugar(self):
        self.turno("La reunión es en la oficina a las nueve.")
        self.turno("Mejor a las diez.")
        self.turno("La reunión no es a las once.")
        self.assertEqual(self.turno("¿A qué hora es la reunión?"), "A las diez.")
        self.turno("La reunión no es a las diez.")
        self.assertEqual(self.turno("¿A qué hora es la reunión?"), missing)
        self.turno("La reunión es a la una de la tarde.")
        self.assertEqual(self.turno("¿Dónde es la reunión?"), "En la oficina.")
        self.assertEqual(self.turno("¿A qué hora es la reunión?"), "A las trece.")

    def test_conjuncion(self):
        self.turno("El viaje es el martes a las ocho y vamos al parque.")
        self.assertEqual(self.turno("¿A qué hora es el viaje?"), "A las ocho.")
        self.assertEqual(self.turno("¿Qué día es hoy?"), missing)
        self.assertEqual(self.turno("¿Qué día es el viaje?"), "El martes.")

    def test_calculo(self):
        self.assertEqual(
            self.turno(
                "Si salgo a las ocho y treinta y cinco y tardo diez minutos, ¿a qué hora llego?"
            ),
            "A las ocho y cuarenta y cinco.",
        )
        self.assertEqual(
            self.turno("Si salgo a las nueve y media y viajo media hora, ¿a qué hora llego?"),
            "A las diez.",
        )
        self.assertEqual(self.turno("¿Cuánto es dieciocho más cuatro?"), "Veintidós.")

    def test_correccion(self):
        self.turno("El paseo será en el parque el miércoles.")
        self.assertEqual(self.turno("Corrección, será el viernes."), "Ya, entonces el viernes.")
        self.assertEqual(self.turno("¿Qué día es el paseo?"), "El viernes.")
        self.assertEqual(self.turno("¿Dónde es el paseo?"), "En el parque.")
        self.assertEqual(self.turno("¿A qué hora es el paseo?"), missing)


if __name__ == "__main__":
    unittest.main()
