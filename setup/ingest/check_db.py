"""Comprueba la base vectorial que dejó la ingesta. Lo corre setup/ingest/test.sh dentro de la imagen de ingesta.

Usa el mismo chunking, el mismo modelo y la misma consulta que la api: si esto pasa, la api encuentra las respuestas.
Sale con 1 si algo falla.
"""

import sys

sys.path.insert(0, "/app/pipelines/ingestion")

import chromadb  # noqa: E402
from sentence_transformers import SentenceTransformer  # noqa: E402

from src.config import settings  # noqa: E402
from src.ingest import smart_recursive_splitter  # noqa: E402
from src.sources import ensure_inputs  # noqa: E402

TOP_K = 3

# Pregunta como la haría un alumno -> texto que tiene que traer alguno de los primeros fragmentos.
QUESTIONS = {
    "Which code editor should I use?": "VS Code",
    "How many weeks is a sprint?": "three calendar weeks",
    "What do they teach in the English lessons?": "job interview",
}

failures = 0


def check(ok, message):
    global failures
    print(("  ✔ " if ok else "  ✘ ") + message)
    if not ok:
        failures += 1


inputs = ensure_inputs(settings)
text = inputs.knowledge_path.read_text(encoding="utf-8")
expected = len(smart_recursive_splitter(text, chunk_size=500, chunk_overlap=50))

client = chromadb.PersistentClient(path=str(settings.vector_db_path))
try:
    collection = client.get_collection(settings.chroma_collection_name)
except Exception as error:  # noqa: BLE001
    print(f"  ✘ La colección {settings.chroma_collection_name} no existe: {error}")
    sys.exit(1)

count = collection.count()
check(count == expected, f"Fragmentos: {count} en la base, {expected} según el chunking del faqs.txt")

model = SentenceTransformer(inputs.model_ref)
for question, needle in QUESTIONS.items():
    vector = model.encode(question, convert_to_numpy=True).tolist()
    documents = collection.query(query_embeddings=[vector], n_results=TOP_K)["documents"][0]
    position = next((i for i, doc in enumerate(documents, 1) if needle in doc), None)
    check(
        position is not None,
        f'"{question}" → "{needle}" '
        + (f"en el fragmento {position} de {TOP_K}" if position else f"no está entre los primeros {TOP_K}"),
    )

sys.exit(1 if failures else 0)
