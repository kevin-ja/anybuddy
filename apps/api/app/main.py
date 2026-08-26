# app/main.py
from fastapi import FastAPI, HTTPException
from langchain_core.messages import ToolMessage
from pydantic import BaseModel

from app.agent.graph import anybuddy_graph  # <-- CAMBIÓ AQUÍ (Agregamos "app.")
from app.agent.tools import KNOWLEDGE_BASE_ERROR_PREFIX
from app.timing import RequestTimer

app = FastAPI(title="AnyBuddy API")


class ChatRequest(BaseModel):
    message: str
    user_id: str


@app.get("/health")
async def health_endpoint():
    """
    Latido barato: contesta sin tocar el LLM, ni Chroma, ni el reranker.

    Existe porque /chat es el unico endpoint que habia y preguntarle "¿estas
    vivo?" cuesta segundos y una llamada a OpenAI. Con esto se puede verificar
    el tunel SSM antes de una prueba de carga, y durante la prueba distinguir
    dos cosas que se parecen desde fuera: la API saturada pero viva (/health
    responde al instante mientras /chat se arrastra) y la API caida (/health
    tampoco contesta).

    Ojo con lo que NO dice: los modelos se cargan al importar el modulo, asi
    que si esa carga falla el proceso ni siquiera arranca y aqui no hay a quien
    preguntarle. Un 200 confirma que el proceso esta en pie, no que la base
    vectorial conteste; eso lo reporta el campo degraded de /chat.
    """
    return {"status": "ok"}


def _knowledge_base_failed(messages) -> bool:
    """
    Busca en el recorrido del grafo si search_academy_faqs devolvio su marca de
    error. Hay que mirar los ToolMessage y no la respuesta final porque el LLM
    recibe ese texto y sigue adelante: redacta una contestacion amable y la API
    devolveria un 200 impecable con la base vectorial caida.
    """
    return any(
        isinstance(message, ToolMessage)
        and str(message.content).startswith(KNOWLEDGE_BASE_ERROR_PREFIX)
        for message in messages
    )


@app.post("/chat")
async def chat_endpoint(request: ChatRequest):
    try:
        timer = RequestTimer()

        inputs = {"messages": [("user", request.message)]}
        # El timer viaja como callback del grafo: asi cronometra el LLM y las
        # tools sin que el grafo sepa que existe. Es una instancia por request,
        # de modo que dos peticiones a la vez no se mezclan los numeros.
        config = {
            "configurable": {"thread_id": request.user_id},
            "callbacks": [timer],
        }

        resultado = await anybuddy_graph.ainvoke(inputs, config)

        respuesta_final = resultado["messages"][-1].content

        # 'response' se mantiene igual que siempre: el bot no se entera de nada
        # si no quiere. 'degraded' se agrega al lado para que quien llame pueda
        # decidir — el test de carga lo cuenta como fallo, el bot puede avisar
        # al alumno de que la respuesta salio sin consultar el reglamento.
        # 'timings_ms' desglosa el total para saber si el tiempo se va en
        # OpenAI (externo, no lo arregla una maquina mas grande) o en el
        # embedding y el reranker (CPU de la caja, eso si). Sin ese corte, un
        # p95 alto no dice que comprar.
        return {
            "response": respuesta_final,
            "degraded": _knowledge_base_failed(resultado["messages"]),
            "timings_ms": timer.report(),
        }

    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))
