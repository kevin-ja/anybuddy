"""
Reloj por request para separar en que se va el tiempo de /chat.

El motivo: un p95 alto no dice que hacer. Si el tiempo se va en OpenAI, una
maquina mas grande no cambia nada y hay que tocar el modelo o el prompt; si se
va en el reranker, es CPU y si se arregla con hierro. Son decisiones opuestas,
asi que hay que poder distinguirlas antes de gastar.

Se usa el sistema de callbacks de LangChain en vez de cronometrar a mano dentro
del grafo: el handler es una instancia por request, no hay estado global que
compartan las peticiones concurrentes, y el grafo queda sin tocar.

Es un handler SINCRONO a proposito. El nodo del agente llama a
model_with_tools.invoke (sincrono) aunque el grafo se invoque con ainvoke; un
AsyncCallbackHandler no engancharia ahi.
"""

import time
from typing import Any

from langchain_core.callbacks import BaseCallbackHandler


class RequestTimer(BaseCallbackHandler):
    """Acumula cuanto tiempo pasa la request dentro del LLM y dentro de cada tool."""

    def __init__(self) -> None:
        self._started_at = time.perf_counter()
        # Los cronometros van por run_id porque las llamadas se pueden solapar
        # (ToolNode ejecuta en paralelo si el LLM pide varias tools a la vez).
        self._llm_runs: dict[Any, float] = {}
        self._tool_runs: dict[Any, tuple[str, float]] = {}

        self.llm_seconds = 0.0
        self.llm_calls = 0
        self.tool_seconds: dict[str, float] = {}

    # --- LLM ---------------------------------------------------------------
    # ChatOpenAI dispara on_chat_model_start, NO on_llm_start. Se cubren los dos
    # por si algun dia se cambia de modelo; ambos terminan en on_llm_end.

    def on_chat_model_start(self, serialized, messages, *, run_id=None, **kwargs):
        self._llm_runs[run_id] = time.perf_counter()

    def on_llm_start(self, serialized, prompts, *, run_id=None, **kwargs):
        self._llm_runs[run_id] = time.perf_counter()

    def on_llm_end(self, response, *, run_id=None, **kwargs):
        self._close_llm(run_id)

    def on_llm_error(self, error, *, run_id=None, **kwargs):
        # Tambien se cierra en error: una llamada que falla despues de 30s de
        # espera es justo la que hay que ver en el informe, no la que se pierde.
        self._close_llm(run_id)

    def _close_llm(self, run_id) -> None:
        started = self._llm_runs.pop(run_id, None)
        if started is None:
            return
        self.llm_seconds += time.perf_counter() - started
        self.llm_calls += 1

    # --- Tools -------------------------------------------------------------

    def on_tool_start(self, serialized, input_str, *, run_id=None, **kwargs):
        name = (serialized or {}).get("name") or "unknown_tool"
        self._tool_runs[run_id] = (name, time.perf_counter())

    def on_tool_end(self, output, *, run_id=None, **kwargs):
        self._close_tool(run_id)

    def on_tool_error(self, error, *, run_id=None, **kwargs):
        self._close_tool(run_id)

    def _close_tool(self, run_id) -> None:
        entry = self._tool_runs.pop(run_id, None)
        if entry is None:
            return
        name, started = entry
        self.tool_seconds[name] = self.tool_seconds.get(name, 0.0) + (
            time.perf_counter() - started
        )

    # --- Resultado ---------------------------------------------------------

    def report(self) -> dict:
        """Devuelve el desglose en milisegundos enteros, listo para el JSON."""
        total = time.perf_counter() - self._started_at
        tools = sum(self.tool_seconds.values())

        # 'overhead' es lo que queda: FastAPI, LangGraph, serializacion. Se
        # recorta en 0 porque si el LLM pide dos tools a la vez ToolNode las
        # corre en paralelo, la suma de tools supera el reloj de pared y la
        # resta se iria a negativo.
        overhead = max(0.0, total - self.llm_seconds - tools)

        return {
            "total": round(total * 1000),
            "llm": round(self.llm_seconds * 1000),
            "llm_calls": self.llm_calls,
            "tools": round(tools * 1000),
            "overhead": round(overhead * 1000),
            "tools_detail": {
                name: round(seconds * 1000)
                for name, seconds in self.tool_seconds.items()
            },
        }
