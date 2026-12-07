-- Datos de ejemplo del portal de trazabilidad. Se ejecuta solo en el
-- primer arranque de la BD, vía /docker-entrypoint-initdb.d/.
CREATE TABLE IF NOT EXISTS lotes (
    id SERIAL PRIMARY KEY,
    producto VARCHAR(100) NOT NULL,
    origen VARCHAR(100) NOT NULL,
    cantidad INTEGER NOT NULL CHECK (cantidad >= 0),
    estado VARCHAR(50) NOT NULL DEFAULT 'registrado',
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO lotes (producto, origen, cantidad, estado) VALUES
    ('café', 'Huatusco, Veracruz', 1200, 'cosechado'),
    ('caña', 'Córdoba, Veracruz', 3500, 'en tránsito'),
    ('maíz', 'Coatepec, Veracruz', 800, 'registrado');
