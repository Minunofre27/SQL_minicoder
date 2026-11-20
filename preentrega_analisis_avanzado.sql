
-- Corregimos las fechas del data set por año/ mes y luego agrupamos mensual x fecha de venta según categoria

WITH ventas_mensuales AS (
    SELECT 
        TO_CHAR(v.fecha_venta, 'YYYY-MM') AS anio_mes,
        p.categoria,
        SUM(v.monto) AS total_ventas
    FROM ventas v
    INNER JOIN productos p ON v.id_producto = p.id_producto
    GROUP BY 
        TO_CHAR(v.fecha_venta, 'YYYY-MM'),
        p.categoria
),

-- Realizamos las agrupaciones y ordenamientos necesarios para el ranking por total de ventas x categoría, Running total y promedio para aplicar CASE WHEN

metricas_ventana AS (
    SELECT 
        anio_mes,
        categoria,
        total_ventas,
        RANK() OVER (
            PARTITION BY anio_mes 
            ORDER BY total_ventas DESC
        ) AS ranking_mensual,
        SUM(total_ventas) OVER (
            PARTITION BY categoria 
            ORDER BY anio_mes ASC
        ) AS total_acumulado_categoria,
        AVG(total_ventas) OVER (
            PARTITION BY categoria
        ) AS promedio_categoria
    FROM ventas_mensuales
)
SELECT 
    anio_mes AS "Año/Mes",
    categoria AS "Categoría",
    total_ventas AS "Running Total",
    ranking_mensual AS "Ranking mes",
        ROUND(promedio_categoria, 2) AS "AVg Categoría",
    CASE 
        WHEN total_ventas >= promedio_categoria THEN 'Exitoso'
        ELSE 'Bajo el promedio'
    END AS "Estado del Mes"
FROM metricas_ventana
ORDER BY 
    anio_mes ASC, 
    ranking_mensual ASC;

-- Y finalmente armamos los select que nos perimitrán evaluar el desempeño de cada mes por ranking de ventas ordenando por año/ mes y Running total










