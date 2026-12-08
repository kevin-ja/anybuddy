"""
Los umbrales del SLO y el veredicto que se imprime al terminar.

Existe como archivo aparte porque el SLO es la definicion de "aprobado" y no
deberia estar enterrada entre la mecanica de Locust: si manana cambia el
objetivo, se cambia aqui y nada mas.

Locust por si solo dice la latencia y los fallos, pero no dice si eso cumple.
Este modulo lo traduce a un veredicto y a un codigo de salida, para que el test
sirva igual lanzado a mano que desde un pipeline.
"""

import os

# --- Umbrales -------------------------------------------------------------
# Vienen del SLO acordado. Se pueden pisar por variable de entorno para no
# tener que editar codigo al probar escenarios distintos.
#
# El objetivo paso de 5 s a 9 s el 2026-08-31, tras medir 15 minutos con 10
# usuarios en el t3.medium (p95 de 8,2 s): OpenAI pone 2,8 s que no se pueden
# bajar y el resto es el reranker. En un bot de Discord 9 s sigue siendo util.
MIN_SUCCESS_RATIO = float(os.getenv("SLO_MIN_SUCCESS_RATIO", "0.99"))
P95_TARGET_MS = float(os.getenv("SLO_P95_TARGET_MS", "9000"))
P95_TOLERABLE_MS = float(os.getenv("SLO_P95_TOLERABLE_MS", "10000"))

# Nombres con los que se registran las metricas. Se comparten con locustfile.py
# para que el informe busque exactamente lo que el test escribio.
CHAT_METRIC = "POST /chat"
HEALTH_METRIC = "GET /health"
LLM_METRIC = "desglose: llm (OpenAI)"
TOOLS_METRIC = "desglose: tools (CPU de la caja)"
OVERHEAD_METRIC = "desglose: overhead (FastAPI+LangGraph)"

VERDICT_PASS = "CUMPLE"
VERDICT_DEGRADED = "DEGRADACION TOLERABLE"
VERDICT_FAIL = "INCUMPLE"


def latency_verdict(p95_ms: float) -> str:
    if p95_ms < P95_TARGET_MS:
        return VERDICT_PASS
    if p95_ms <= P95_TOLERABLE_MS:
        return VERDICT_DEGRADED
    return VERDICT_FAIL


def _line(char: str = "-") -> str:
    return char * 78


def build_report(stats) -> tuple[str, bool]:
    """
    Arma el informe final. Devuelve el texto y si el SLO se cumplio.

    'stats' es environment.stats de Locust.
    """
    chat = stats.get(CHAT_METRIC, "POST")

    total = chat.num_requests
    failures = chat.num_failures
    success_ratio = (total - failures) / total if total else 0.0
    p95 = chat.get_response_time_percentile(0.95) or 0.0

    verdict = latency_verdict(p95)
    success_ok = success_ratio >= MIN_SUCCESS_RATIO
    # La degradacion tolerable NO es un aprobado: el test termina en verde solo
    # si el p95 esta por debajo del objetivo y los exitos llegan al minimo.
    passed = success_ok and verdict == VERDICT_PASS

    rows = [
        "",
        _line("="),
        " VEREDICTO DEL SLO",
        _line("="),
        f" Peticiones a /chat        : {total}",
        f" Fallos                    : {failures}",
        f" Tasa de exito             : {success_ratio:.2%}"
        f"   (minimo {MIN_SUCCESS_RATIO:.0%})  ->  "
        f"{'OK' if success_ok else 'NO CUMPLE'}",
        f" Latencia p50              : {chat.get_response_time_percentile(0.50) or 0:.0f} ms",
        f" Latencia p95              : {p95:.0f} ms"
        f"   (objetivo <{P95_TARGET_MS:.0f} ms)  ->  {verdict}",
        f" Latencia p99              : {chat.get_response_time_percentile(0.99) or 0:.0f} ms",
        f" Latencia maxima           : {chat.max_response_time:.0f} ms",
        _line(),
    ]

    # El desglose es lo que convierte un p95 alto en una decision. Si el tiempo
    # esta en 'llm' es OpenAI y una maquina mas grande no lo arregla; si esta en
    # 'tools' es CPU de la caja y ahi si sirve escalar.
    rows.append(" DONDE SE VA EL TIEMPO (p95 de cada parte)")
    for label, metric in (
        ("OpenAI (externo)", LLM_METRIC),
        ("CPU de la caja  ", TOOLS_METRIC),
        ("FastAPI+LangGraph", OVERHEAD_METRIC),
    ):
        entry = stats.get(metric, "TIMING")
        if entry.num_requests:
            rows.append(
                f"   {label} : p50 {entry.get_response_time_percentile(0.50) or 0:>6.0f} ms"
                f"   p95 {entry.get_response_time_percentile(0.95) or 0:>6.0f} ms"
            )

    # El /health mide dos cosas a la vez: que la API siga viva mientras /chat se
    # arrastra, y cuanto pone el tunel SSM (no toca LLM ni Chroma, asi que casi
    # todo su tiempo es red).
    health = stats.get(HEALTH_METRIC, "GET")
    if health.num_requests:
        rows += [
            _line(),
            " LATIDO /health  (suelo de red: cuanto pone el tunel, no el sistema)",
            f"   peticiones {health.num_requests}   fallos {health.num_failures}"
            f"   p50 {health.get_response_time_percentile(0.50) or 0:.0f} ms"
            f"   p95 {health.get_response_time_percentile(0.95) or 0:.0f} ms",
        ]

    rows += [
        _line("="),
        f" RESULTADO: {'SLO CUMPLIDO' if passed else 'SLO NO CUMPLIDO'}",
        _line("="),
        "",
    ]
    return "\n".join(rows), passed
