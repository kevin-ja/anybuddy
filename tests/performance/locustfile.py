"""
Escenario nominal: la carga esperada de los alumnos durante 1 hora.

Que modela y por que estos numeros:

  30 usuarios virtuales, no 20. El SLO dice dos cosas que parecen contradecirse:
  "hasta 20 simultaneos" y "0,25 req/s". Los 20 son solapamiento observado, no
  personas escribiendo. 30 alumnos preguntando cada 2 minutos dan exactamente
  0,25 req/s, y el solapamiento sale solo. Si durante el test sube por encima de
  20, ya es sintoma de que la latencia se esta yendo.

  Espera exponencial, no uniforme. Un alumno no pregunta con metronomo: las
  peticiones llegan en rachas. La exponencial reproduce esas rachas manteniendo
  la media en 2 minutos, y las rachas son justo lo que rompe un sistema. Una
  espera uniforme daria un caudal mas limpio y un resultado optimista.

  Reparto 80 / 10 / 10. Ocho de cada diez preguntas son de reglamento, que es la
  unica que hace trabajo de verdad en la caja.

Lanzarlo: ver el README de esta carpeta.
"""

import os
import random
import time
import uuid

import gevent
import requests
from locust import FastHttpUser, events, task

from questions import DEADLINE_QUESTIONS, FAQ_QUESTIONS, LINK_QUESTIONS
from slo import (
    CHAT_METRIC,
    HEALTH_METRIC,
    LLM_METRIC,
    OVERHEAD_METRIC,
    TOOLS_METRIC,
    build_report,
)

# Media de espera entre preguntas de un mismo alumno. 120 s = 1 cada 2 minutos.
THINK_TIME_SECONDS = float(os.getenv("THINK_TIME_SECONDS", "120"))

# Cada cuanto late el /health de fondo.
HEALTH_INTERVAL_SECONDS = float(os.getenv("HEALTH_INTERVAL_SECONDS", "5"))

_health_greenlet = None


# =====================================================================
# METRICAS PROPIAS
# =====================================================================
def _record(name: str, milliseconds: float, request_type: str = "TIMING") -> None:
    """
    Mete un numero en las estadisticas de Locust como si fuera una peticion.

    Es un truco a proposito: Locust solo calcula percentiles de lo que registra
    como peticion, asi que registrando aqui el desglose que devuelve la API se
    obtiene el p95 de la parte de OpenAI y el p95 de la parte de CPU por
    separado, en la misma tabla y sin post-procesar nada.
    """
    events.request.fire(
        request_type=request_type,
        name=name,
        response_time=milliseconds,
        response_length=0,
        exception=None,
        context={},
    )


def _record_breakdown(timings: dict, kind: str) -> None:
    _record(LLM_METRIC, timings.get("llm", 0))
    _record(TOOLS_METRIC, timings.get("tools", 0))
    _record(OVERHEAD_METRIC, timings.get("overhead", 0))
    # Por tipo de pregunta: sirve para ver si bajo carga se degradan todas por
    # igual o solo las que pasan por el reranker.
    _record(f"por tipo: {kind}", timings.get("total", 0))


# =====================================================================
# EL ALUMNO
# =====================================================================
class StudentUser(FastHttpUser):
    """Un alumno haciendo preguntas al bot."""

    # Generoso a proposito: una peticion que tarda 40 s incumple el SLO pero
    # tiene que quedar MEDIDA. Si el cliente cortara antes, la latencia real
    # quedaria escondida detras de un timeout y el informe mentiria por lo bajo.
    network_timeout = 120.0
    connection_timeout = 30.0

    def wait_time(self):
        # Exponencial acotada. El tope evita que un usuario se quede dormido
        # 15 minutos y deje de aportar carga durante media prueba.
        return min(random.expovariate(1.0 / THINK_TIME_SECONDS), THINK_TIME_SECONDS * 4)

    def on_start(self):
        # Un id estable por usuario virtual: es el thread_id de la conversacion.
        self.user_id = f"perf-{uuid.uuid4().hex[:8]}"

    @task(80)
    def ask_about_regulations(self):
        self._ask(random.choice(FAQ_QUESTIONS), "reglamento")

    @task(10)
    def ask_for_link(self):
        self._ask(random.choice(LINK_QUESTIONS), "link")

    @task(10)
    def ask_for_deadline(self):
        self._ask(random.choice(DEADLINE_QUESTIONS), "fecha")

    # -----------------------------------------------------------------
    def _ask(self, question: str, kind: str) -> None:
        payload = {"message": question, "user_id": self.user_id}

        with self.client.post(
            "/chat",
            json=payload,
            name=CHAT_METRIC,
            catch_response=True,
        ) as response:

            if response.status_code != 200:
                response.failure(f"HTTP {response.status_code}")
                return

            try:
                body = response.json()
            except Exception as exc:
                response.failure(f"respuesta no es JSON: {exc}")
                return

            # AQUI ESTA LA TRAMPA QUE HAY QUE CAZAR. Si Chroma se cae, la tool
            # devuelve su error como texto, el LLM redacta igual algo amable y
            # la API contesta 200. Un test ingenuo lo contaria como exito y
            # daria 100% con el sistema roto. La API marca degraded para eso.
            if body.get("degraded"):
                response.failure("degraded: la base vectorial no respondio")
                _record_breakdown(body.get("timings_ms", {}), kind)
                return

            if not (body.get("response") or "").strip():
                response.failure("respuesta vacia")
                return

            response.success()
            _record_breakdown(body.get("timings_ms", {}), kind)


# =====================================================================
# LATIDO DE FONDO
# =====================================================================
def _health_loop(host: str) -> None:
    """
    Golpea /health cada pocos segundos durante toda la prueba.

    Da dos cosas que /chat no puede dar:
      - Distinguir "saturada pero viva" de "muerta". Si /health sigue en 3 ms
        mientras /chat tarda 30 s, el cuello esta en el LLM o el reranker, no en
        el proceso.
      - El suelo de red. /health no toca LLM ni Chroma, asi que su latencia es
        practicamente lo que pone el tunel SSM. Sin ese numero no se sabe cuanto
        del p95 de /chat es del sistema y cuanto del camino hasta el.
    """
    url = f"{host.rstrip('/')}/health"
    while True:
        start = time.perf_counter()
        try:
            resp = requests.get(url, timeout=10)
            elapsed_ms = (time.perf_counter() - start) * 1000
            if resp.status_code == 200:
                _record(HEALTH_METRIC, elapsed_ms, request_type="GET")
            else:
                events.request.fire(
                    request_type="GET",
                    name=HEALTH_METRIC,
                    response_time=elapsed_ms,
                    response_length=0,
                    exception=Exception(f"HTTP {resp.status_code}"),
                    context={},
                )
        except Exception as exc:
            events.request.fire(
                request_type="GET",
                name=HEALTH_METRIC,
                response_time=(time.perf_counter() - start) * 1000,
                response_length=0,
                exception=exc,
                context={},
            )
        gevent.sleep(HEALTH_INTERVAL_SECONDS)


# =====================================================================
# ARRANQUE Y CIERRE
# =====================================================================
@events.test_start.add_listener
def on_test_start(environment, **kwargs):
    """
    Comprueba el tunel ANTES de arrancar y levanta el latido de fondo.

    Sin esta comprobacion, un tunel SSM mal montado se descubre cuando la prueba
    de una hora ya arranco y solo produjo errores de conexion.
    """
    global _health_greenlet

    host = environment.host or ""
    try:
        resp = requests.get(f"{host.rstrip('/')}/health", timeout=10)
        resp.raise_for_status()
        print(f"[preflight] /health OK en {host} -> {resp.json()}")
    except Exception as exc:
        print(f"[preflight] NO se pudo alcanzar {host}/health : {exc}")
        print("[preflight] ¿esta levantado el tunel SSM? Abortando.")
        if environment.runner is not None:
            environment.runner.quit()
        return

    _health_greenlet = gevent.spawn(_health_loop, host)


@events.test_stop.add_listener
def on_test_stop(environment, **kwargs):
    global _health_greenlet
    if _health_greenlet is not None:
        _health_greenlet.kill(block=False)
        _health_greenlet = None


@events.quitting.add_listener
def on_quitting(environment, **kwargs):
    """
    Imprime el veredicto y decide el codigo de salida.

    Locust dice la latencia; no dice si cumple. Traducirlo aqui hace que el test
    sirva igual lanzado a mano que desde un pipeline, que solo mira el exit code.
    """
    report, passed = build_report(environment.stats)
    print(report)
    environment.process_exit_code = 0 if passed else 1
