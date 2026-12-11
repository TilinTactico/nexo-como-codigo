# Informe de rendimiento — Unidad 2 (NEXO como Código)

- **Fecha:** 6–7 de diciembre de 2026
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

- **Escenario (línea base):** 5 usuarios virtuales (VUs) en bucle durante 30 s, contra el endpoint principal del portal (página de lotes, que consulta la base de datos).
- **Rampa (7 de diciembre):** el mismo script, con `--vus 20 --duration 60s` y luego `--vus 50 --duration 60s` por CLI, sin editar el archivo.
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

## 5. Resultados de la rampa (7 de diciembre de 2026)

### 20 VUs, 60 s (10:13 CST)

| Métrica | Valor |
|---|---|
| Usuarios virtuales (VUs) | 20 (constantes, 60 s) |
| Iteraciones completadas | 1114 (18.25/s) |
| Peticiones HTTP | 1114 (18.25 req/s) |
| `http_req_duration` media | 84.45 ms |
| `http_req_duration` mediana | 80.98 ms |
| `http_req_duration` p90 | 86.87 ms |
| `http_req_duration` p95 | **88.61 ms** |
| `http_req_duration` máxima | 404.69 ms |
| `http_req_duration` mínima | 75.35 ms |
| `http_req_failed` | **0.00 %** (0 de 1114) |
| Chequeos (`status es 200`) | 1114/1114 (100 %) |
| Duración de iteración (media) | 1.08 s |
| Datos recibidos | 1.2 MB (19 kB/s) |
| Datos enviados | 133 kB (2.2 kB/s) |

**Umbrales:** `p(95) < 500 ms` ✓ (88.61 ms) · `http_req_failed < 1 %` ✓ (0.00 %).

### 50 VUs, 60 s (10:15 CST)

| Métrica | Valor |
|---|---|
| Usuarios virtuales (VUs) | 50 (constantes, 60 s) |
| Iteraciones completadas | 2719 (44.48/s) |
| Peticiones HTTP | 2719 (44.48 req/s) |
| `http_req_duration` media | 109.66 ms |
| `http_req_duration` mediana | 83.91 ms |
| `http_req_duration` p90 | 188.5 ms |
| `http_req_duration` p95 | **244.5 ms** |
| `http_req_duration` máxima | 968.42 ms |
| `http_req_duration` mínima | 75.51 ms |
| `http_req_failed` | **0.00 %** (0 de 2719) |
| Chequeos (`status es 200`) | 2719/2719 (100 %) |
| Duración de iteración (media) | 1.11 s |
| Datos recibidos | 2.8 MB (46 kB/s) |
| Datos enviados | 326 kB (5.3 kB/s) |

**Umbrales:** `p(95) < 500 ms` ✓ (244.5 ms) · `http_req_failed < 1 %` ✓ (0.00 %).

### 5.1 Gráficas comparativas (5, 20 y 50 VUs)

```mermaid
xychart-beta
    title "Latencia del Portal vs. Carga Concurrente (ms)"
    x-axis ["5 VUs (Base)", "20 VUs (Rampa 1)", "50 VUs (Rampa 2)"]
    y-axis "Latencia (ms)" 0 --> 550
    bar [84.6, 84.45, 109.66]
    bar [96.26, 88.61, 244.5]
    line [500, 500, 500]
```

*Leyenda:* barra izquierda = latencia media (`84.6`, `84.45`, `109.66 ms`); barra derecha = percentil `p95` (`96.26`, `88.61`, `244.5 ms`); línea superior = umbral SLA máximo permitido (`500 ms`).

```mermaid
xychart-beta
    title "Throughput Sostenido del Portal (req/s)"
    x-axis ["5 VUs (Base)", "20 VUs (Rampa 1)", "50 VUs (Rampa 2)"]
    y-axis "Peticiones / segundo" 0 --> 50
    bar [4.56, 18.25, 44.48]
```

## 6. Análisis

- **Latencia baja y estable.** La media (84.6 ms) y la mediana (82.8 ms) están muy pegadas, y el p95 (96.26 ms) queda a menos de una quinta parte del umbral de 500 ms. El máximo (142 ms) es un pico aislado, no una degradación sostenida. La latencia incluye el túnel WireGuard y el salto a Azure (`northcentralus`), así que el portal responde bien a pesar de la distancia.
- **Cero errores.** Las 140 peticiones devolvieron 200 y los 140 chequeos pasaron. No hubo fallos de conexión, de TLS ni de base de datos durante la prueba.
- **Throughput acorde a la carga.** Con 5 VUs y ~1 s por iteración (la iteración incluye el tiempo de espera entre peticiones del script), el portal sirvió 4.56 req/s sin saturarse. Es una línea base de carga ligera, no el límite de la VM.
- **Capacidad.** A 5 VUs la VM (`Standard_B2as_v2`, 2 vCPU / 4 GiB) está lejos de saturarse: la latencia no crece con el tiempo y no hay errores. El cuello de botella probable a cargas mayores sería el servidor de aplicación (un solo proceso de gunicorn) o la base de datos, no la red.
- **Rampa a 20 VUs: sin cambio.** Con 20 VUs el p95 (88.61 ms) es prácticamente igual al de la línea base (96.26 ms) y la media (84.45 ms) no se mueve. El portal sirve 18.25 req/s sin degradarse: a 20 usuarios concurrentes la VM sigue sobrada.
- **Rampa a 50 VUs: la latencia empieza a crecer, sin errores.** Con 50 VUs el p95 sube a 244.5 ms (la mitad del umbral) y la media a 109.66 ms, con un máximo de 968 ms. El throughput llega a 44.48 req/s y los errores siguen en 0.00 % (2719/2719). La mediana (83.91 ms) apenas cambia, así que la mayoría de las peticiones sigue siendo rápida; lo que crece es la cola (p90 188.5 ms, p95 244.5 ms), señal de que el servidor de aplicación empieza a ser el cuello de botella. El límite real está por encima de 50 VUs: a 50 el portal todavía cumple los dos umbrales con holgura.

### 6.1 Correlación con el monitoreo (Zabbix 7.2)

Durante las ejecuciones de `k6`, el tablero de Zabbix (`hua-mon01`) monitoreó de forma continua tanto al generador de carga (`hua-mon01`) como al servidor objetivo en Azure (`cld-app01`, reportando por el túnel WireGuard `10.10.99.1`):

- **A 5 y 20 VUs (`4.56` y `18.25 req/s`):** la utilización de CPU, memoria disponible y tráfico de red en `cld-app01` permanecieron en zona verde sin activar ningún *trigger* de sobrecarga; la latencia `p95` se mantuvo prácticamente plana (`96.26 ms` y `88.61 ms`), confirmando que el enlace WireGuard y PostgreSQL 16 operan con amplio margen.
- **A 50 VUs (`44.48 req/s`):** el incremento de la cola de latencia (`p90` a `188.5 ms` y `p95` a `244.5 ms`) frente a una mediana estable (`83.91 ms`) y `0.00 %` de errores refleja contención en el proceso de aplicación (Gunicorn) antes de agotar RAM, disco o ancho de banda del túnel. Ninguno de los 5 nodos perdió conectividad en Zabbix ni disparó falsas alertas SMTP durante la prueba.

## 7. Línea base y trabajo pendiente

- **Línea base (esta prueba):** 5 VUs, 30 s → p95 96.26 ms, 0 % de errores, 4.56 req/s.
- **Rampa (7 de diciembre):** 20 VUs, 60 s → p95 88.61 ms, 0 % de errores, 18.25 req/s; 50 VUs, 60 s → p95 244.5 ms, 0 % de errores, 44.48 req/s. El límite real de la VM está por encima de 50 VUs; no se alcanzó en esta rampa.
- **Costo:** la VM cuesta ~36–40 USD/mes encendida 24/7; el crédito de Azure for Students (100 USD) cubre unos 2.5 meses. Hay que destruirla al final del proyecto (`tofu destroy`).

## 8. Conclusión

El portal de trazabilidad supera la línea base y la rampa con holgura: a 5 VUs el p95 es de 96 ms, a 20 VUs de 89 ms y a 50 VUs de 245 ms, siempre frente a un umbral de 500 ms y con cero errores en 3973 peticiones en total. La infraestructura (VM, túnel WireGuard, contenedores) se comporta de forma estable bajo estas cargas. El límite de capacidad real está por encima de 50 usuarios concurrentes; si en la defensa se quiere afinar, habría que probar 100 VUs o más.

---
Firmado: Khristian Pommier Gómez, Integrante C.
