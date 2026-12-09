"""Portal mínimo de trazabilidad — Grupo Sierra Verde Agroindustrial (NEXO).

Flask + Postgres. La conexión a la BD se pasa por DATABASE_URL
(en el despliegue la pone docker compose desde el Vault); el valor
por defecto solo sirve para pruebas locales y no lleva contraseña
real. No hay secretos en este archivo.

SSO (C3): login OIDC contra Keycloak (realm sierraverde, cliente
público portal-trazabilidad, Authorization Code + PKCE, sin secret).
El servidor habla con Keycloak por el túnel WireGuard
(https://auth.sierraverde.test, vía /etc/hosts en cld-app01) y el
navegador por el port-forward del laptop
(https://auth.sierraverde.test:8443). El certificado de Keycloak es
autofirmado en el laboratorio, por eso verify=False.
"""

import os

from flask import Flask, jsonify, redirect, request, session, url_for
import psycopg2
from psycopg2.extras import RealDictCursor
from authlib.integrations.flask_client import OAuth

app = Flask(__name__)
app.secret_key = os.environ.get("SECRET_KEY") or os.urandom(24).hex()

DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql://portal@db:5432/trazabilidad",
)

# Keycloak: URL del servidor (túnel, para discovery/token/userinfo) y
# URL que ve el navegador (port-forward :8443 en el laptop de la demo).
KEYCLOAK_URL = os.environ.get(
    "KEYCLOAK_URL", "https://auth.sierraverde.test"
)
KEYCLOAK_BROWSER_URL = os.environ.get(
    "KEYCLOAK_BROWSER_URL", KEYCLOAK_URL
)
KEYCLOAK_REALM = os.environ.get("KEYCLOAK_REALM", "sierraverde")
KEYCLOAK_CLIENT_ID = os.environ.get(
    "KEYCLOAK_CLIENT_ID", "portal-trazabilidad"
)
# URL pública del portal (para la redirect_uri registrada en Keycloak).
# El valor real viene de la variable de entorno PORTAL_PUBLIC_URL, que
# el compose pone desde cloud_public_ip (group_vars/all/vars.yml). Este
# archivo se despliega por copia (no es plantilla Jinja), así que el
# valor por defecto NO puede usar {{ cloud_public_ip }}: es solo un
# respaldo para pruebas locales y nunca debe llevar la IP de la nube.
PORTAL_PUBLIC_URL = os.environ.get(
    "PORTAL_PUBLIC_URL", "https://localhost"
)

oauth = OAuth(app)
oauth.register(
    name="keycloak",
    server_metadata_url=(
        f"{KEYCLOAK_URL}/realms/{KEYCLOAK_REALM}"
        "/.well-known/openid-configuration"
    ),
    # Solo la URL de autorización usa la del navegador (:8443); el
    # token, userinfo y JWKS salen del discovery (servidor, :443).
    authorize_url=(
        f"{KEYCLOAK_BROWSER_URL}/realms/{KEYCLOAK_REALM}"
        "/protocol/openid-connect/auth"
    ),
    client_id=KEYCLOAK_CLIENT_ID,
    client_kwargs={
        "scope": "openid profile email",
        # Certificado autofirmado del laboratorio.
        "verify": False,
        # PKCE (cliente público, sin secret).
        "code_challenge_method": "S256",
    },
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


def current_user():
    return session.get("user")


@app.route("/health")
def health():
    return jsonify({"status": "ok"})


@app.route("/login")
def login():
    redirect_uri = f"{PORTAL_PUBLIC_URL}/auth/callback"
    return oauth.keycloak.authorize_redirect(redirect_uri)


@app.route("/auth/callback")
def auth_callback():
    token = oauth.keycloak.authorize_access_token()
    userinfo = oauth.keycloak.userinfo()
    session["user"] = {
        "username": userinfo.get("preferred_username"),
        "email": userinfo.get("email"),
        "name": userinfo.get("name"),
    }
    return redirect(url_for("index"))


@app.route("/logout")
def logout():
    session.pop("user", None)
    return redirect(url_for("index"))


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
    user = current_user()
    if user:
        sesion = (
            f"<p>Sesión: <b>{user.get('username') or ''}</b>"
            f" ({user.get('email') or ''}) · "
            f"<a href=\"/logout\">Cerrar sesión</a></p>"
        )
    else:
        sesion = "<p><a href=\"/login\">Iniciar sesión con Keycloak</a></p>"
    return f"""<!doctype html>
<html lang="es"><head><meta charset="utf-8">
<title>Portal de trazabilidad — Sierra Verde</title></head>
<body><h1>Portal de trazabilidad — Grupo Sierra Verde Agroindustrial</h1>
{sesion}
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
    if not current_user():
        return jsonify({"error": "se requiere iniciar sesión"}), 401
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
