"""Portal mínimo de trazabilidad — Grupo Sierra Verde Agroindustrial (NEXO).

Flask + Postgres. La conexión a la BD se pasa por DATABASE_URL
(en el despliegue la pone docker compose desde el Vault); el valor
por defecto solo sirve para pruebas locales y no lleva contraseña
real. No hay secretos en este archivo.
"""

import os

from flask import Flask, jsonify, request
import psycopg2
from psycopg2.extras import RealDictCursor

app = Flask(__name__)

DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql://portal@db:5432/trazabilidad",
)

# La tabla se crea sola si no existe (el seed.sql la alimenta con datos
# de ejemplo en el primer arranque de la BD).
CREATE_TABLE_SQL = """
CREATE TABLE IF NOT EXISTS lotes (
    id SERIAL PRIMARY KEY,
    producto VARCHAR(100) NOT NULL,
    origen VARCHAR(100) NOT NULL,
    cantidad INTEGER NOT NULL CHECK (cantidad >= 0),
    estado VARCHAR(50) NOT NULL DEFAULT 'registrado',
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
"""


def get_conn():
    return psycopg2.connect(DATABASE_URL, cursor_factory=RealDictCursor)


def ensure_table():
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(CREATE_TABLE_SQL)


@app.route("/health")
def health():
    return jsonify({"status": "ok"})


@app.route("/")
def index():
    try:
        ensure_table()
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id, producto, origen, cantidad, estado, creado_en "
                    "FROM lotes ORDER BY id"
                )
                lotes = cur.fetchall()
    except Exception as e:  # noqa: BLE001 - el portal muestra el error y sigue
        return (
            f"<h1>Portal de trazabilidad</h1>"
            f"<p>Error al leer la BD: {e}</p>",
            500,
        )
    filas = "".join(
        f"<tr><td>{l['id']}</td><td>{l['producto']}</td><td>{l['origen']}</td>"
        f"<td>{l['cantidad']}</td><td>{l['estado']}</td>"
        f"<td>{l['creado_en']}</td></tr>"
        for l in lotes
    )
    return f"""<!doctype html>
<html lang="es"><head><meta charset="utf-8">
<title>Portal de trazabilidad — Sierra Verde</title></head>
<body><h1>Portal de trazabilidad — Grupo Sierra Verde Agroindustrial</h1>
<table border="1"><tr><th>ID</th><th>Producto</th><th>Origen</th>
<th>Cantidad</th><th>Estado</th><th>Creado</th></tr>{filas}</table>
<p>API: GET /api/lotes · POST /api/lotes · GET /health</p>
</body></html>"""


@app.route("/api/lotes", methods=["GET"])
def listar_lotes():
    ensure_table()
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, producto, origen, cantidad, estado, creado_en "
                "FROM lotes ORDER BY id"
            )
            lotes = cur.fetchall()
    return jsonify([dict(l) for l in lotes])


@app.route("/api/lotes", methods=["POST"])
def crear_lote():
    data = request.get_json(force=True, silent=True) or {}
    producto = (data.get("producto") or "").strip()
    origen = (data.get("origen") or "").strip()
    cantidad = data.get("cantidad")
    estado = (data.get("estado") or "registrado").strip()
    if not producto or not origen or cantidad is None:
        return jsonify({"error": "faltan producto, origen o cantidad"}), 400
    try:
        cantidad = int(cantidad)
    except (TypeError, ValueError):
        return jsonify({"error": "cantidad debe ser un número entero"}), 400
    if cantidad < 0:
        return jsonify({"error": "cantidad no puede ser negativa"}), 400
    ensure_table()
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO lotes (producto, origen, cantidad, estado) "
                "VALUES (%s, %s, %s, %s) "
                "RETURNING id, producto, origen, cantidad, estado, creado_en",
                (producto, origen, cantidad, estado),
            )
            lote = dict(cur.fetchone())
    return jsonify(lote), 201


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8000)
