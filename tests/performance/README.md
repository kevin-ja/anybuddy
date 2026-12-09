# Prueba de carga

Mide si la infraestructura actual aguanta la carga esperada de los alumnos, y
despues hasta donde aguanta.

Hay dos escenarios:

| Archivo | Que responde | Cuando |
|---|---|---|
| `locustfile.py` | ¿aguanta la carga esperada durante 1 hora? | primero |
| `stress.py` | ¿hasta donde aguanta? | despues, solo si el primero paso |

## El SLO

| Metrica | Objetivo |
|---|---|
| Peticiones con exito | >= 99 % |
| Latencia p95 | < 9 s |
| p95 entre 9 y 10 s | degradacion tolerable (no es aprobado) |
| p95 > 10 s | incumple |

Los umbrales viven en `slo.py` y se pueden pisar con variables de entorno.

El objetivo era 5 s hasta el 2026-08-31. Se subio a 9 s despues de medir 15 minutos
con 10 usuarios contra el `t3.medium`: la parte de OpenAI se queda en 2,8 s de p95
y no se puede negociar, y el resto se lo lleva el reranker en las preguntas de
reglamento. Los 5 s se habian fijado a ojo, antes de tener ese desglose.

## Por que Locust corre fuera de la EC2

Porque si corriera dentro, el generador de carga competiria por los mismos 2
vCPU que estamos midiendo y falsearia el resultado por lo bajo. La caja no tiene
puerto abierto a internet, asi que el camino es un tunel SSM.

Ese tunel tiene un coste en latencia que **no** es del sistema. Por eso el test
late contra `/health` de fondo durante toda la prueba: `/health` no toca ni el
LLM ni Chroma, asi que su latencia es practicamente lo que pone el tunel. El
informe final lo imprime aparte para poder descontarlo.

## Preparar

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r tests/performance/requirements.txt
mkdir -p tests/performance/resultados     # Locust no la crea sola
```

Levantar el tunel en OTRA terminal y dejarlo abierto:

```bash
INSTANCE_ID=$(terraform -chdir=infra/terraform/serve output -raw instance_id)

aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["8080"],"localPortNumber":["8080"]}'
```

Comprobar que el tunel esta vivo antes de gastar una hora:

```bash
curl -s http://localhost:8080/health     # -> {"status":"ok"}
```

El test lo comprueba igualmente al arrancar y aborta si no responde.

## Correr el escenario nominal (1 hora)

```bash
cd tests/performance

locust -f locustfile.py \
  --host http://localhost:8080 \
  --headless \
  --users 30 --spawn-rate 1 \
  --run-time 1h \
  --csv resultados/nominal
```

30 usuarios, no 20. El SLO dice "hasta 20 simultaneos" y tambien "0,25 req/s".
Los 20 son solapamiento observado, no personas escribiendo: 30 alumnos
preguntando cada 2 minutos dan exactamente 0,25 req/s, y el solapamiento sale
solo. Si durante la prueba pasa de 20, ya es senal de que la latencia se va.

`--spawn-rate 1` entra despacio a proposito: soltar 30 usuarios de golpe crea un
pico artificial que no existe en la realidad y que ensucia el p95 del principio.

Al terminar, el exit code es 0 si el SLO se cumplio y 1 si no.

### Antes de la hora entera, un ensayo

```bash
locust -f locustfile.py --host http://localhost:8080 --headless \
  --users 5 --spawn-rate 1 --run-time 3m \
  --csv resultados/ensayo
```

Confirma que el tunel, las metricas y el informe funcionan sin quemar una hora.

## Correr el estres

Solo despues de que el nominal pase.

```bash
locust -f stress.py \
  --host http://localhost:8080 \
  --headless \
  --csv resultados/estres
```

No lleva `--users` ni `--run-time`: los escalones estan en `stress.py` y Locust
los usa en su lugar. Por defecto 5-10-20-40-60-80 usuarios, 5 minutos cada uno
(30 minutos en total), con la espera bajada a 30 s para que cada escalon pese.

Se ajustan sin tocar codigo:

```bash
STRESS_STEPS=10,25,50,100 STRESS_STEP_MINUTES=4 locust -f stress.py ...
```

## Leer el resultado

El informe final imprime el veredicto y, debajo, **donde se va el tiempo**. Esa
segunda parte es la que dice que hacer:

| Si el p95 alto esta en... | Significa | Que lo arregla |
|---|---|---|
| `llm (OpenAI)` | la espera es de OpenAI | **no** una maquina mas grande: modelo, prompt, o menos llamadas |
| `tools (CPU de la caja)` | embedding + Chroma + reranker | mas CPU: si sirve escalar |
| `overhead` | FastAPI y LangGraph | casi nunca es esto |

Medido en vacio antes de empezar, OpenAI se lleva ~90 % del total y las tools
~300 ms. Con eso ya se sabe que hay un suelo de ~3 s por peticion (son dos
llamadas al LLM: una para elegir la herramienta y otra para redactar) que
ninguna maquina baja. Lo que el test tiene que revelar es cuanto crece la parte
de CPU cuando 20 peticiones se pisan en 2 vCPU.

Tambien conviene mirar `por tipo: reglamento` contra `por tipo: link`: si bajo
carga solo se degrada la primera, el cuello es el reranker.

## Fallos que no son fallos

- **`degraded: la base vectorial no respondio`** — la API contesto 200 pero sin
  poder consultar el reglamento. Cuenta como fallo a proposito: es un sistema
  roto que sin esta comprobacion se veria como exito.
- **HTTP 429** — es rate limit de OpenAI, no de la infraestructura. Si aparecen
  muchos, el limite encontrado es el de la cuenta de OpenAI, no el de la caja.

## Coste

Cada peticion son 2 llamadas a `gpt-4o-mini`. La hora completa son ~900
peticiones (~1800 llamadas): centimos. El estres, al bajar la espera a 30 s,
gasta bastante mas por minuto.

## Mientras corre

Vigilar la caja desde otra terminal:

```bash
aws ssm start-session --target "$INSTANCE_ID"
docker stats
```

CPU, memoria y si algun contenedor esta siendo matado por falta de RAM (la caja
es un t3.medium de 4 GB y cada contenedor tiene su techo: api 2,5 GB, Chroma
256 MB, bot 128 MB).
