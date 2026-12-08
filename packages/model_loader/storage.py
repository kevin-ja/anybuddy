"""Descarga, comprobacion y cache de los modelos.

Baja el .tar.gz por HTTPS, comprueba su sha256 y lo extrae en el cache. La
carpeta del cache lleva el inicio del sha256 en el nombre: si el modelo cambia
en manifest.py, la carpeta vieja no coincide y se baja el nuevo sin tener que
borrar nada a mano.
"""

import hashlib
import pathlib
import shutil
import tarfile
import tempfile
import urllib.request


def ensure_model(cache_dir, *, name: str, url: str, sha256: str) -> pathlib.Path:
    """Deja el modelo extraido en ``cache_dir`` y devuelve su carpeta.

    Si ya esta en el cache con el mismo sha256, no baja nada. Si el archivo
    bajado no coincide con ``sha256``, falla sin tocar el cache.
    """
    if not cache_dir:
        raise ValueError(f"model_loader: falta cache_dir para '{name}'.")

    cache = pathlib.Path(cache_dir)
    model_dir = cache / f"{name}-{sha256[:12]}"

    if model_dir.exists() and any(model_dir.iterdir()):
        print(f"✅ {name} ya en cache: {model_dir}")
        return model_dir

    cache.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        tar_path = pathlib.Path(tmp) / f"{name}.tar.gz"

        print(f"📦 Descargando {url} ...")
        digest = hashlib.sha256()
        with urllib.request.urlopen(url) as resp, open(tar_path, "wb") as out:
            while chunk := resp.read(1024 * 1024):
                digest.update(chunk)
                out.write(chunk)

        if digest.hexdigest() != sha256:
            raise RuntimeError(
                f"model_loader: el sha256 de {name} no coincide.\n"
                f"  esperado: {sha256}\n  obtenido: {digest.hexdigest()}"
            )

        extract_dir = pathlib.Path(tmp) / name
        with tarfile.open(tar_path) as tar:
            tar.extractall(extract_dir, filter="data")
        extract_dir.rename(model_dir)

    # Versiones viejas del mismo modelo: ya no se usan y ocupan disco.
    for old in cache.glob(f"{name}*"):
        if old.is_dir() and old != model_dir:
            shutil.rmtree(old, ignore_errors=True)

    print(f"📂 {name} listo en: {model_dir}")
    return model_dir
