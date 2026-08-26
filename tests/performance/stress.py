"""
Escenario de estres: subir la carga por escalones hasta encontrar el limite.

Se corre DESPUES de validar el SLO, no antes. El nominal responde "¿aguanta lo
que se espera?"; este responde "¿hasta donde aguanta?", que es lo que hace falta
para dimensionar la infraestructura.

Reutiliza el mismo StudentUser del escenario nominal a proposito: si el usuario
virtual fuera distinto, los numeros de los dos tests no serian comparables y el
limite encontrado aqui no diria nada sobre el caso real.

Dos diferencias con el nominal:

  - La espera baja a 30 s por defecto. Con 120 s harian falta cientos de
    usuarios virtuales para saturar la caja, y el cuello se movería al generador
    de carga en vez de al sistema medido. Con 30 s cada escalon de usuarios pesa
    cuatro veces mas y el limite aparece con numeros manejables.

  - Una LoadTestShape marca los escalones. Locust la detecta sola por estar en
    este archivo, y por eso -u y -r no hacen falta al lanzarlo: los pisa la
    shape.

Lanzarlo: ver el README de esta carpeta.
"""

import os

from locust import LoadTestShape

# Importar el modulo entero registra sus listeners (preflight, latido, informe)
# y trae StudentUser al espacio de nombres para que Locust lo encuentre.
from locustfile import StudentUser  # noqa: F401

# Minutos que dura cada escalon. Tienen que ser suficientes para que la cola se
# estabilice: si se mide durante el transitorio, la latencia sale mas baja de lo
# que realmente es a ese nivel de carga.
STEP_MINUTES = float(os.getenv("STRESS_STEP_MINUTES", "5"))

# Los escalones. Arranca por debajo de la carga real para tener referencia, pasa
# por el pico esperado (20) y sigue hasta bien por encima.
STEP_USERS = [int(u) for u in os.getenv("STRESS_STEPS", "5,10,20,40,60,80").split(",")]

SPAWN_RATE = float(os.getenv("STRESS_SPAWN_RATE", "2"))


class SteppedLoad(LoadTestShape):
    """Sube la concurrencia por escalones y para al terminar el ultimo."""

    def tick(self):
        run_time = self.get_run_time()
        step_seconds = STEP_MINUTES * 60

        index = int(run_time // step_seconds)
        if index >= len(STEP_USERS):
            return None  # se acabaron los escalones -> Locust detiene la prueba

        return STEP_USERS[index], SPAWN_RATE
