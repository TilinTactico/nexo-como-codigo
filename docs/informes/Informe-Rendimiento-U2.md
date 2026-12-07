# Informe de rendimiento — Unidad 2 (NEXO como Código)

- **Fecha:** 6 de diciembre de 2026
- **Responsable:** Khristian Pommier Gómez (Integrante C)
- **Ámbito:** Portal de trazabilidad (`cld-app01`) y monitoreo Zabbix (`hua-mon01`).
- **Herramienta:** k6 v2.4.0, script `/opt/zabbix/k6/portal-smoke.js` (en `hua-mon01`).

## 1. Objetivo

Medir la línea base de capacidad del portal de trazabilidad en la nube: latencia, tasa de errores y throughput bajo carga ligera, para dejar un punto de comparación antes de la defensa y del simulacro de desastre.

## 2. Entorno de la prueba

| Elemento | Detalle |
|---|---|
| Generador de carga | `hua-mon01` (10.10.40.10, Debian 13, 2 vCPU / 1.9 GiB), k6 v2.4.0 |
| Objetivo | `https://20.25.253.143` (`cld-app01`, Azure `northcentralus`) |
| Ruta | `hua-mon01` → túnel WireGuard (`10.10.99.1` → `10.10.99.2`) → Nginx → portal Flask → Postgres 16 |
| VM del portal | `Standard_B2as_v2` (AMD, 2 vCPU / 4 GiB), Debian 13, Docker (portal + Postgres + Nginx) |
| Certificado | Autofirmado; k6 usa `--insecure-skip-tls-verify` |

Comando ejecutado desde el `ctl`:

```bash
ansible hua-mon01 -m shell -a "K6_TARGET_URL=https://20.25.253.143 k6 run --insecure-skip-tls-verify /opt/zabbix/k6/portal-smoke.js" -b --vault-password-file ~/.nexo_vault_pass
```

## 3. Metodología

- **Escenario:** 5 usuarios virtuales (VUs) en bucle durante 30 s, contra el endpoint principal del portal (página de lotes, que consulta la base de datos).
- **Umbrales definidos en el script:** `p(95) < 500 ms` para `http_req_duration` y `rate < 0.01` (menos del 1 % de errores) para `http_req_failed`.
- **Métricas recogidas:** duración de petición (media, mediana, p90, p95, máximo), tasa de errores, peticiones por segundo, iteraciones y bytes transferidos.

## 4. Resultados (6 de diciembre de 2026, 19:59 CST)

| Métrica | Valor |
|---|---|
| Usuarios virtuales (VUs) | 5 (constantes, 30 s) |
| Iteraciones completadas | 140 (4.56/s) |
| Peticiones HTTP | 140 (4.56 req/s) |
| `http_req_duration` media | 84.6 ms |
| `http_req_duration` mediana | 82.8 ms |
| `http_req_duration` p90 | 88.11 ms |
| `http_req_duration` p95 | **96.26 ms** |
| `http_req_duration` máxima | 142.02 ms |
| `http_req_duration` mínima | 78.7 ms |
| `http_req_failed` | **0.00 %** (0 de 140) |
| Chequeos (`status es 200`) | 140/140 (100 %) |
| Duración de iteración (media) | 1.09 s |
| Datos recibidos | 153 kB (5.0 kB/s) |
| Datos enviados | 21 kB (670 B/s) |

**Umbrales:** `p(95) < 500 ms` ✓ (96.26 ms) · `http_req_failed < 1 %` ✓ (0.00 %).

## 5. Análisis

- **Latencia baja y estable.** La media (84.6 ms) y la mediana (82.8 ms) están muy pegadas, y el p95 (96.26 ms) queda a menos de una quinta parte del umbral de 500 ms. El máximo (142 ms) es un pico aislado, no una degradación sostenida. La latencia incluye el túnel WireGuard y el salto a Azure (`northcentralus`), así que el portal responde bien a pesar de la distancia.
- **Cero errores.** Las 140 peticiones devolvieron 200 y los 140 chequeos pasaron. No hubo fallos de conexión, de TLS ni de base de datos durante la prueba.
- **Throughput acorde a la carga.** Con 5 VUs y ~1 s por iteración (la iteración incluye el tiempo de espera entre peticiones del script), el portal sirvió 4.56 req/s sin saturarse. Es una línea base de carga ligera, no el límite de la VM.
- **Capacidad.** A 5 VUs la VM (`Standard_B2as_v2`, 2 vCPU / 4 GiB) está lejos de saturarse: la latencia no crece con el tiempo y no hay errores. El cuello de botella probable a cargas mayores sería el servidor de aplicación (un solo proceso de gunicorn) o la base de datos, no la red.

## 6. Línea base y trabajo pendiente

- **Línea base (esta prueba):** 5 VUs, 30 s → p95 96.26 ms, 0 % de errores, 4.56 req/s.
- **Pendiente para la defensa:** una prueba de rampa (por ejemplo 5 → 20 → 50 VUs) para encontrar el punto donde la latencia o los errores empiezan a crecer y fijar el límite real de la VM. Con ese dato se puede justificar si el tamaño `Standard_B2as_v2` alcanza o si conviene subir de tamaño.
- **Costo:** la VM cuesta ~36–40 USD/mes encendida 24/7; el crédito de Azure for Students (100 USD) cubre unos 2.5 meses. Hay que destruirla al final del proyecto (`tofu destroy`).

## 7. Conclusión

El portal de trazabilidad supera la prueba de carga ligera con holgura: p95 de 96 ms frente a un umbral de 500 ms y cero errores en 140 peticiones. La infraestructura (VM, túnel WireGuard, contenedores) se comporta de forma estable bajo esta carga. Queda pendiente la prueba de rampa para fijar el límite de capacidad antes de la defensa.

---
Firmado: Khristian Pommier Gómez, Integrante C.
