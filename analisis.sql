/* =====================================================================
   PROYECTO FINAL (CAPSTONE) - SQL / PostgreSQL
   Archivo : analisis.sql
   Base    : capstone_project  (ejecutar antes estructura.sql)
   Autor   : <Carlos Ramos Diaz>  |  Comisión: <N°#93630>

   PROBLEMA DE NEGOCIO
   La dirección de la tienda online quiere saber: (1) quiénes son sus
   mejores clientes, (2) cómo evolucionan las ventas mes a mes, (3) qué
   productos no rotan, (4) qué se vende mejor en cada categoría y
   (5) a qué clientes estamos perdiendo.

   REGLAS DE NEGOCIO (decisiones explícitas sobre los datos)
   - Solo cuentan pedidos 'completado': los cancelados/pendientes no
     generaron ingreso y inflarían los totales.
   - Fecha de corte del análisis: 2026-10-31 (último día con datos). Se
     usa una fecha fija y no CURRENT_DATE para que los resultados sean
     reproducibles.
   - Moneda: pesos argentinos (ARS).
   ===================================================================== */


/* =====================================================================
   PASO 0 - AUDITORÍA DE CALIDAD (antes de analizar, mirar los datos)
   ===================================================================== */

-- 0.1 Tipos de datos: confirmamos que fechas sean DATE y montos NUMERIC,
--     porque sumar/ordenar texto o floats daría resultados incorrectos.

SELECT 
table_name, 
column_name, 
data_type
FROM information_schema.columns
WHERE table_name IN ('clientes', 'productos', 'pedidos')
ORDER BY table_name, ordinal_position;

-- 0.2 Nulos en columnas críticas. COUNT(*) - COUNT(col) cuenta los NULL
--     porque COUNT(col) ignora los desconocidos.

SELECT
    COUNT(*) AS total_filas,
    COUNT(*) - COUNT(fecha_pedido)    AS fecha_pedido_NULA,
    COUNT(*) - COUNT(precio_unitario) AS precio_unitario_NULO,
    COUNT(*) - COUNT(descuento)       AS descuento_NULO
FROM pedidos;

-- 0.3 Distribución por estado: justifica el filtro 'completado'
--     de las reglas de negocio.

SELECT
    estado,
    COUNT(*) AS cantidad_pedidos,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS porcentaje
FROM pedidos
GROUP BY estado
ORDER BY cantidad_pedidos DESC;


/* =====================================================================
   PASO 1 - LIMPIEZA Y TRANSFORMACIÓN (capa limpia reutilizable)
   Se crea una vista para aplicar las reglas UNA sola vez y no repetir
   COALESCE en cada consulta (menos errores y código más legible).
   ===================================================================== */

CREATE OR REPLACE VIEW v_ventas_limpias AS
SELECT
    pe.pedido_id,
    pe.cliente_id,
    pe.producto_id,
    pr.nombre AS producto,
    pr.categoria,
    pe.fecha_pedido,
    pe.cantidad,
    pe.canal,
    COALESCE(pe.precio_unitario, pr.precio_lista) AS precio_final,
    COALESCE(pe.descuento, 0) AS descuento_aplicado,
    ROUND(
        pe.cantidad * COALESCE(pe.precio_unitario, pr.precio_lista) * (1 - COALESCE(pe.descuento, 0)),
        2
    ) AS monto_total
FROM pedidos pe
JOIN productos pr ON pe.producto_id = pr.producto_id
WHERE pe.estado = 'completado'
  AND pe.fecha_pedido IS NOT NULL
  AND pe.fecha_pedido <= DATE '2026-10-31';



-- 1.1 Control anti "explosión de filas": el JOIN es N a 1 (muchas líneas -> un
--     producto), por lo tanto las filas NO deben cambiar. Ambas cifras deben ser iguales.

SELECT
    (SELECT COUNT(*) FROM pedidos WHERE estado = 'completado' AND fecha_pedido IS NOT NULL AND fecha_pedido <= DATE '2026-10-31') AS filas_origen,
    (SELECT COUNT(*) FROM v_ventas_limpias) AS filas_vista;



-- 1.2 Control de calidad final: no deben quedar nulos en el monto.

SELECT COUNT(*) AS montos_nulos
FROM v_ventas_limpias
WHERE monto_total IS NULL;


/* =====================================================================
   CONSULTA 1 - TOP 5 CLIENTES POR GASTO TOTAL  (JOIN + GROUP BY + SUM)
   Pregunta: ¿quiénes concentran más facturación?
   ===================================================================== */

-- Agrupamos por cliente_id (clave única) y no por nombre: hay clientes
-- homónimos y agrupar por nombre los fusionaría por error.

SELECT
    c.cliente_id,
    c.nombre,
    COALESCE(c.ciudad, 'Sin dato') AS ciudad,
    COUNT(v.pedido_id) AS cantidad_compras,
    SUM(v.monto_total) AS gasto_total_ars
FROM v_ventas_limpias v
JOIN clientes c ON v.cliente_id = c.cliente_id
GROUP BY c.cliente_id, c.nombre, c.ciudad
ORDER BY gasto_total_ars DESC
LIMIT 5;

-- Complemento: ¿cuánto pesan los 5 mejores sobre la facturación total?
-- Sirve para medir el riesgo de depender de pocos clientes.

WITH gasto_por_cliente AS (
    SELECT cliente_id, SUM(monto_total) AS gasto_cliente
    FROM v_ventas_limpias
    GROUP BY cliente_id
),
top_5 AS (
    SELECT gasto_cliente
    FROM gasto_por_cliente
    ORDER BY gasto_cliente DESC
    LIMIT 5
)
SELECT
    (SELECT SUM(gasto_cliente) FROM top_5) AS facturacion_top_5,
    (SELECT SUM(gasto_cliente) FROM gasto_por_cliente) AS facturacion_total,
    ROUND(
        (SELECT SUM(gasto_cliente) FROM top_5) * 100.0 /
        NULLIF((SELECT SUM(gasto_cliente) FROM gasto_por_cliente), 0),
        2
    ) AS porcentaje_concentracion;

/* =====================================================================
   CONSULTA 2 - VENTAS TOTALES POR MES  (funciones de fecha + LAG)
   Pregunta: ¿hay tendencia o estacionalidad?
   ===================================================================== */

-- Ventas por año con EXTRACT: el cierre de 2026 tiene solo 10 meses,
-- así que se compara también el promedio mensual para no sacar una
-- conclusión falsa de "2026 vendió menos".

WITH ventas_mensuales AS (
    SELECT
        DATE_TRUNC('month', fecha_pedido)::DATE AS mes,
        COUNT(pedido_id) AS pedidos,
        SUM(monto_total) AS venta_mensual
    FROM v_ventas_limpias
    GROUP BY DATE_TRUNC('month', fecha_pedido)
)
SELECT
    TO_CHAR(mes, 'YYYY-MM') AS periodo,
    pedidos,
    venta_mensual,
    LAG(venta_mensual) OVER (ORDER BY mes) AS mes_anterior,
    ROUND(
        (venta_mensual - LAG(venta_mensual) OVER (ORDER BY mes)) * 100.0 /
        NULLIF(LAG(venta_mensual) OVER (ORDER BY mes), 0),
        2
    ) AS variacion_pct
FROM ventas_mensuales
ORDER BY mes;

SELECT
    EXTRACT(YEAR FROM fecha_pedido)::INT AS anio,
    COUNT(DISTINCT DATE_TRUNC('month', fecha_pedido)) AS meses_con_datos,
    SUM(monto_total) AS venta_anual,
    ROUND(
        SUM(monto_total) / COUNT(DISTINCT DATE_TRUNC('month', fecha_pedido)),
        2
    ) AS promedio_mensual
FROM v_ventas_limpias
GROUP BY EXTRACT(YEAR FROM fecha_pedido)
ORDER BY anio;

/* =====================================================================
   CONSULTA 3 - 3 PRODUCTOS MENOS VENDIDOS
   Pregunta: ¿qué productos no rotan y ocupan espacio/capital?
   ===================================================================== */

-- Partimos de productos con LEFT JOIN: un producto con CERO ventas no
-- aparece en v_ventas_limpias, y con un JOIN normal quedaría fuera
-- del ranking justo siendo el "menos vendido".

SELECT
    pr.producto_id,
    pr.nombre,
    pr.categoria,
    COALESCE(SUM(v.cantidad), 0) AS unidades_vendidas,
    COALESCE(SUM(v.monto_total), 0) AS ingreso_total
FROM productos pr
LEFT JOIN v_ventas_limpias v ON pr.producto_id = v.producto_id
GROUP BY pr.producto_id, pr.nombre, pr.categoria
ORDER BY unidades_vendidas ASC, ingreso_total ASC
LIMIT 3;

/* =====================================================================
   CONSULTA 4 - RANKING POR CATEGORÍA CON RANK()  (Window Function)
   Pregunta: dentro de cada categoría, ¿qué productos lideran?
   ===================================================================== */

-- PARTITION BY categoria reinicia el ranking en cada categoría.
-- Se usa RANK() (y no ROW_NUMBER) para que dos productos con el mismo
-- ingreso compartan posición en lugar de desempatar arbitrariamente.


WITH ventas_producto AS (
    SELECT
        categoria,
        producto_id,
        producto,
        SUM(cantidad) AS unidades,
        SUM(monto_total) AS ingreso_total
    FROM v_ventas_limpias
    GROUP BY categoria, producto_id, producto
)
SELECT
    categoria,
    producto,
    unidades,
    ingreso_total,
    RANK() OVER (PARTITION BY categoria ORDER BY ingreso_total DESC) AS ranking_categoria
FROM ventas_producto
ORDER BY categoria, ranking_categoria;

-- Variante: ranking de CLIENTES por categoría según lo que compraron
-- (los 2 mejores de cada una). Se agrega por cliente antes de rankear: las
-- líneas individuales tienen precios de lista iguales y generarían empates
-- masivos en el puesto 1 (ranking sin valor analítico).


WITH ventas_cliente_categoria AS (
    SELECT 
        pr.categoria,
        c.cliente_id,
        c.nombre AS cliente,
        SUM(pe.cantidad) AS unidades_compradas,
        SUM(
            pe.cantidad 
            * COALESCE(pe.precio_unitario, pr.precio_lista) 
            * (1 - COALESCE(pe.descuento, 0))
        ) AS total_gastado_ars
    FROM pedidos pe
    INNER JOIN clientes c 
        ON pe.cliente_id = c.cliente_id
    INNER JOIN productos pr 
        ON pe.producto_id = pr.producto_id
    WHERE pe.estado = 'completado'
      AND pe.fecha_pedido <= '2026-10-31'
    GROUP BY 
        pr.categoria,
        c.cliente_id,
        c.nombre
),
ranking_clientes AS (
    SELECT 
        categoria,
        cliente_id,
        cliente,
        unidades_compradas,
        total_gastado_ars,
        DENSE_RANK() OVER (
            PARTITION BY categoria 
            ORDER BY total_gastado_ars DESC, unidades_compradas DESC
        ) AS puesto
    FROM ventas_cliente_categoria
)
SELECT 
    categoria,
    puesto,
    cliente_id,
    cliente,
    unidades_compradas,
    ROUND(total_gastado_ars, 2) AS total_gastado_ars
FROM ranking_clientes
WHERE puesto <= 2
ORDER BY 
    categoria ASC, 
    puesto ASC, 
    total_gastado_ars DESC;


/* =====================================================================
   CONSULTA 5 - ANÁLISIS DE CHURN (BAJAS)  (LEFT JOIN + IS NULL)
   Pregunta: ¿a qué clientes estamos perdiendo?
   Definición: cliente sin compras completadas en los 6 meses previos a
   la fecha de corte (2026-10-31), o que nunca compró.
   ===================================================================== */

-- LEFT JOIN con la condición de fecha DENTRO del ON (no en el WHERE):
-- si la pusiéramos en el WHERE, el LEFT JOIN se comportaría como INNER
-- y los clientes sin compras recientes desaparecerían del resultado.


-- Resumen para el informe: churn reciente vs. clientes que nunca compraron.


SELECT
    c.cliente_id,
    c.nombre,
    c.email,
    c.fecha_alta,
    MAX(v_hist.fecha_pedido) AS ultima_compra_historica,
    CASE
        WHEN MAX(v_hist.fecha_pedido) IS NULL THEN 'Nunca compró'
        ELSE 'Churn reciente (> 6 meses sin comprar)'
    END AS estado_cliente
FROM clientes c
LEFT JOIN v_ventas_limpias v_reciente
    ON c.cliente_id = v_reciente.cliente_id
    AND v_reciente.fecha_pedido > DATE '2026-10-31' - INTERVAL '6 months'
LEFT JOIN v_ventas_limpias v_hist
    ON c.cliente_id = v_hist.cliente_id
WHERE v_reciente.pedido_id IS NULL
GROUP BY c.cliente_id, c.nombre, c.email, c.fecha_alta
ORDER BY ultima_compra_historica NULLS FIRST;

WITH base_churn AS (
    SELECT
        c.cliente_id,
        MAX(v_hist.fecha_pedido) AS ultima_compra
    FROM clientes c
    LEFT JOIN v_ventas_limpias v_reciente
        ON c.cliente_id = v_reciente.cliente_id
        AND v_reciente.fecha_pedido > DATE '2026-10-31' - INTERVAL '6 months'
    LEFT JOIN v_ventas_limpias v_hist
        ON c.cliente_id = v_hist.cliente_id
    WHERE v_reciente.pedido_id IS NULL
    GROUP BY c.cliente_id
)
SELECT
    CASE
        WHEN ultima_compra IS NULL THEN 'Nunca compró'
        ELSE 'Churn reciente (> 6 meses)'
    END AS motivo,
    COUNT(*) AS cantidad_clientes,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS porcentaje
FROM base_churn
GROUP BY 1;


/* =====================================================================
   CONSULTA 6 - SEGMENTACIÓN GOLD / SILVER / BRONZE Y COMPRA ANUAL
   Pregunta: ¿cómo se reparte la base de clientes por valor y cuánto
   gasta en promedio cada segmento por año?
   ===================================================================== */



-- Promedio de compra anual por cliente (EXTRACT para el año).
-- Se divide por clientes distintos de cada año: así el promedio no se
-- distorsiona por la cantidad de líneas.


WITH gasto_historico AS (
    SELECT
        c.cliente_id,
        COALESCE(SUM(v.monto_total), 0) AS gasto_total
    FROM clientes c
    LEFT JOIN v_ventas_limpias v ON c.cliente_id = v.cliente_id
    GROUP BY c.cliente_id
),
segmentos AS (
    SELECT
        cliente_id,
        gasto_total,
        CASE
            WHEN gasto_total = 0 THEN 'Sin compras'
            WHEN NTILE(3) OVER (ORDER BY gasto_total DESC) = 1 THEN 'Gold'
            WHEN NTILE(3) OVER (ORDER BY gasto_total DESC) = 2 THEN 'Silver'
            ELSE 'Bronze'
        END AS segmento
    FROM gasto_historico
)
SELECT
    segmento,
    COUNT(*) AS cantidad_clientes,
    SUM(gasto_total) AS facturacion_segmento,
    ROUND(AVG(gasto_total), 2) AS gasto_promedio_historico
FROM segmentos
GROUP BY segmento
ORDER BY facturacion_segmento DESC;

WITH gasto_historico AS (
    SELECT cliente_id, SUM(monto_total) AS gasto_total
    FROM v_ventas_limpias
    GROUP BY cliente_id
),
segmentos AS (
    SELECT
        cliente_id,
        CASE NTILE(3) OVER (ORDER BY gasto_total DESC)
            WHEN 1 THEN 'Gold'
            WHEN 2 THEN 'Silver'
            ELSE 'Bronze'
        END AS segmento
    FROM gasto_historico
)
SELECT
    EXTRACT(YEAR FROM v.fecha_pedido)::INT AS anio,
    s.segmento,
    COUNT(DISTINCT v.cliente_id) AS clientes_activos,
    SUM(v.monto_total) AS venta_total,
    ROUND(SUM(v.monto_total) / COUNT(DISTINCT v.cliente_id), 2) AS promedio_anual_por_cliente
FROM v_ventas_limpias v
JOIN segmentos s ON v.cliente_id = s.cliente_id
GROUP BY EXTRACT(YEAR FROM v.fecha_pedido), s.segmento
ORDER BY anio, promedio_anual_por_cliente DESC;


/* =====================================================================
   EXTRA A - WHERE vs HAVING
   WHERE filtra filas ANTES de agrupar; HAVING filtra grupos DESPUÉS.
   ===================================================================== */

-- Categorías con más de 1 millón en ventas del canal 'web'.
-- 'canal' se filtra con WHERE (dato de cada fila, reduce el trabajo del
-- GROUP BY) y el monto acumulado con HAVING (solo existe tras agregar).


SELECT
    categoria,
    COUNT(pedido_id) AS pedidos_web,
    SUM(monto_total) AS venta_web_ars
FROM v_ventas_limpias
WHERE canal = 'web'
GROUP BY categoria
HAVING SUM(monto_total) > 1000000
ORDER BY venta_web_ars DESC;


/* =====================================================================
   EXTRA B - OPTIMIZACIÓN: EXPLAIN ANALYZE
   Se compara el plan con y sin índice sobre pedidos.cliente_id para ver
   cómo pasa de Seq Scan (lee toda la tabla) a Index/Bitmap Scan.
   ===================================================================== */

-- Con el índice idx_pedidos_cliente creado en estructura.sql

EXPLAIN ANALYZE
SELECT cliente_id, COUNT(*), SUM(cantidad)
FROM pedidos
WHERE cliente_id = 42
GROUP BY cliente_id;


-- Lo quitamos para comparar, y lo recreamos para dejar la base como estaba.

DROP INDEX IF EXISTS idx_pedidos_cliente;

EXPLAIN ANALYZE
SELECT cliente_id, COUNT(*), SUM(cantidad)
FROM pedidos
WHERE cliente_id = 42
GROUP BY cliente_id;

-- 3. Recreamos el índice para dejar la base optimizada como estaba
CREATE INDEX idx_pedidos_cliente ON pedidos(cliente_id);

-- Nota: con solo 3.000 filas PostgreSQL puede elegir Seq Scan igual (es más
-- barato leer una tabla chica completa). La diferencia se nota con millones de filas.
