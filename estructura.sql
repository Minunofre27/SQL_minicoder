/* =====================================================================
   PROYECTO FINAL (CAPSTONE) - SQL / PostgreSQL
   Archivo   : estructura.sql
   Autor   : <Carlos Ramos Diaz>  |  Comisión: <N°#93630>
   Contenido : creación de tablas, restricciones, índices y carga del dataset
   Negocio   : tienda online de tecnología y accesorios (ventas 2024-2026)

   CÓMO EJECUTARLO EN DBEAVER
   1) Conectate a PostgreSQL (base 'postgres') y ejecutá SOLO esta línea
      (Ctrl+Enter). CREATE DATABASE no puede correr dentro de un script
      con transacción:

CREATE DATABASE capstone_project;

   2) Refrescá las conexiones (F5), creá una conexión nueva a la base
      'capstone_project' (o cambiá la base activa con Ctrl+9).
   3) Abrí este archivo y ejecutalo completo con "Execute Script" (Alt+X).
   ===================================================================== */

-- Idempotente: se puede volver a correr desde cero sin errores
DROP TABLE IF EXISTS pedidos        CASCADE;
DROP TABLE IF EXISTS productos      CASCADE;
DROP TABLE IF EXISTS clientes       CASCADE;

/* ---------------------------------------------------------------------
   1. ESTRUCTURA (DDL)
   Modelo (3 tablas, como pide la consigna): clientes 1--N pedidos N--1 productos
   Cada fila de 'pedidos' es una línea de compra (un producto de un pedido).
   --------------------------------------------------------------------- */

CREATE TABLE clientes (
    cliente_id   INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre       VARCHAR(80)  NOT NULL,
    email        VARCHAR(120) NOT NULL UNIQUE,
    ciudad       VARCHAR(60),                 -- puede venir vacía desde el origen
    fecha_alta   DATE         NOT NULL
);

CREATE TABLE productos (
    producto_id  INTEGER       GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre       VARCHAR(80)   NOT NULL,
    categoria    VARCHAR(40)   NOT NULL,
    precio_lista NUMERIC(10,2) NOT NULL CHECK (precio_lista > 0)
);

CREATE TABLE pedidos (
    pedido_id       INTEGER       GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cliente_id      INTEGER       NOT NULL REFERENCES clientes(cliente_id),
    producto_id     INTEGER       NOT NULL REFERENCES productos(producto_id),
    fecha_pedido    DATE,                      -- columna crítica: hay faltantes en el origen
    cantidad        INTEGER       NOT NULL CHECK (cantidad > 0),
    precio_unitario NUMERIC(10,2),             -- columna crítica: hay faltantes en el origen
    descuento       NUMERIC(4,2)  CHECK (descuento BETWEEN 0 AND 1),  -- 0.10 = 10 %
    estado          VARCHAR(15)   NOT NULL
                    CHECK (estado IN ('completado', 'cancelado', 'pendiente')),
    canal           VARCHAR(15)   NOT NULL
                    CHECK (canal IN ('web', 'app', 'tienda'))
);

-- Índices sobre columnas que se usan seguido en JOIN y WHERE (ver Módulo 6)
CREATE INDEX idx_pedidos_cliente   ON pedidos (cliente_id);
CREATE INDEX idx_pedidos_fecha     ON pedidos (fecha_pedido);
CREATE INDEX idx_pedidos_producto  ON pedidos (producto_id);

/* ---------------------------------------------------------------------
   2. CARGA DE DATOS
   Se generan con generate_series y una semilla fija, así todos los
   estudiantes obtienen exactamente los mismos resultados.
   --------------------------------------------------------------------- */

SELECT setseed(0.42);   -- reproducibilidad de random()

-- 2.1 Productos (24 productos, 6 categorías)
INSERT INTO productos (nombre, categoria, precio_lista) VALUES
 ('Notebook 14"',          'Computación',  850000.00),
 ('Notebook 15" Gamer',    'Computación', 1450000.00),
 ('Monitor 24"',           'Computación',  260000.00),
 ('Monitor 27" 4K',        'Computación',  480000.00),
 ('Teclado mecánico',      'Periféricos',   65000.00),
 ('Mouse inalámbrico',     'Periféricos',   28000.00),
 ('Webcam Full HD',        'Periféricos',   42000.00),
 ('Mousepad XL',           'Periféricos',   12000.00),
 ('Auriculares Bluetooth', 'Audio',         55000.00),
 ('Auriculares Gamer',     'Audio',         78000.00),
 ('Parlante portátil',     'Audio',         62000.00),
 ('Micrófono USB',         'Audio',         90000.00),
 ('Smartphone gama media', 'Telefonía',    390000.00),
 ('Smartphone gama alta',  'Telefonía',    950000.00),
 ('Funda protectora',      'Telefonía',     15000.00),
 ('Cargador rápido 65W',   'Telefonía',     32000.00),
 ('Router WiFi 6',         'Redes',         88000.00),
 ('Switch 8 puertos',      'Redes',         36000.00),
 ('Cable HDMI 2m',         'Redes',          9000.00),
 ('Placa de red USB',      'Redes',         14000.00),
 ('Disco SSD 1TB',         'Almacenamiento',120000.00),
 ('Disco externo 2TB',     'Almacenamiento',105000.00),
 ('Pendrive 128GB',        'Almacenamiento', 18000.00),
 ('Tarjeta microSD 256GB', 'Almacenamiento',26000.00);

-- 2.2 Clientes (200 clientes; ~10 % sin ciudad)
INSERT INTO clientes (nombre, email, ciudad, fecha_alta)
SELECT
    (ARRAY['Ana','Luis','Marta','Diego','Sofía','Martín','Lucía','Pablo','Valentina','Federico',
           'Camila','Nicolás','Julieta','Andrés','Carolina','Tomás','Florencia','Gustavo','Paula','Ramiro'])
        [1 + (g % 20)] || ' ' ||
    (ARRAY['García','Rodríguez','López','Martínez','Pérez','Gómez','Fernández','Díaz','Sosa','Romero',
           'Torres','Álvarez','Ruiz','Acosta','Benítez'])
        [1 + ((g * 7) % 15)],
    'cliente' || g || '@mail.com',
    CASE WHEN random() < 0.10 THEN NULL
         ELSE (ARRAY['General Roca','Neuquén','Cipolletti','Bariloche','Bahía Blanca',
                     'Buenos Aires','Córdoba','Rosario'])[1 + floor(random() * 8)::int]
    END,
    DATE '2023-01-01' + floor(random() * 365)::int
FROM generate_series(1, 200) AS g;

-- 2.3 Pedidos (3.000 líneas de compra entre 01/01/2024 y 31/10/2026)
--     Los clientes 1-139 compran durante todo el período; los clientes
--     140-170 dejaron de comprar a fines de marzo 2026 (casos de churn);
--     los clientes 171-200 nunca compraron.
INSERT INTO pedidos (cliente_id, producto_id, fecha_pedido, cantidad,
                     precio_unitario, descuento, estado, canal)
SELECT
    t.cid,
    t.pid,
    CASE WHEN t.cid >= 140
         THEN DATE '2024-01-01' + t.d1          -- hasta 30/03/2026
         ELSE DATE '2024-01-01' + t.d2          -- hasta 31/10/2026
    END,
    1 + floor(random() * 3)::int,
    -- ~4 % de precios faltantes (error de carga en origen)
    CASE WHEN random() < 0.04 THEN NULL ELSE pr.precio_lista END,
    -- ~25 % sin descuento informado (NULL = "no se registró", no es lo mismo que 0 %)
    CASE WHEN random() < 0.25 THEN NULL
         ELSE (ARRAY[0.00, 0.05, 0.10, 0.15])[1 + floor(random() * 4)::int]
    END,
    CASE WHEN t.r < 0.85 THEN 'completado'
         WHEN t.r < 0.93 THEN 'cancelado'
         ELSE 'pendiente' END,
    (ARRAY['web','app','tienda'])[1 + floor(random() * 3)::int]
FROM (
    SELECT 1 + floor(random() * 170)::int AS cid,
           -- productos más baratos se venden más: sesgo hacia los primeros IDs bajos/altos
           1 + floor(power(random(), 1.6) * 24)::int AS pid,
           floor(random() * 820)::int  AS d1,
           floor(random() * 1035)::int AS d2,
           random() AS r
    FROM generate_series(1, 3000)
) AS t
JOIN productos pr ON pr.producto_id = t.pid;

-- ~1 % de líneas sin fecha (dato faltante intencional para practicar limpieza)
UPDATE pedidos
SET    fecha_pedido = NULL
WHERE  pedido_id % 97 = 0;

/* ---------------------------------------------------------------------
   3. VERIFICACIÓN RÁPIDA DE LA CARGA
   --------------------------------------------------------------------- */
SELECT 'clientes'       AS tabla, COUNT(*) AS filas FROM clientes
UNION ALL SELECT 'productos',       COUNT(*) FROM productos
UNION ALL SELECT 'pedidos',         COUNT(*) FROM pedidos;
