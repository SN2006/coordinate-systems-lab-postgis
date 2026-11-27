-- Студент №14

-- Завдання 1. Огляд даних

SELECT category, COUNT(*) AS total
FROM places
GROUP BY category
ORDER BY total DESC;

SELECT kind, COUNT(*) AS total
FROM areas
GROUP BY kind
ORDER BY total DESC;

-- Завдання 2. Площа трьома способами

SELECT name,
       ST_Area(geom) AS area_degrees,
       ST_Area(geom::geography) AS area_geography_m2,
       ST_Area(ST_Transform(geom, 32636)) AS area_utm_m2,
       ST_Area(ST_Transform(geom, 32636)) /
       ST_Area(geom::geography) AS ratio
FROM areas
WHERE kind = 'університет'
ORDER BY area_geography_m2 DESC;

-- Завдання 3. Об’єкти в радіусі

SELECT category, COUNT(*) AS total
FROM places
WHERE ST_DWithin(
              geom,
              ST_GeogFromText('POINT(30.47708 50.42891)'),
              440
      )
GROUP BY category
ORDER BY total DESC;

-- Завдання 4. Входження в полігон

-- 4.1. П'ять полігонів з найбільшою кількістю об'єктів

SELECT a.name, COUNT(p.id) AS inside
FROM areas a
         LEFT JOIN places p ON ST_Contains(a.geom, p.geom::geometry)
GROUP BY a.id, a.name
ORDER BY inside DESC, a.name
LIMIT 5;

-- 4.2. Кількість порожніх полігонів

SELECT COUNT(*) AS empty_areas
FROM (
     SELECT a.id
     FROM areas a
          LEFT JOIN places p ON ST_Contains(a.geom, p.geom::geometry)
     GROUP BY a.id
     HAVING COUNT(p.id) = 0
) AS empty;

-- 4.3. Об'єкти на території університету

SELECT p.name, p.category
FROM areas a
         JOIN places p ON ST_Contains(a.geom, p.geom::geometry)
WHERE a.name = 'Державний університет телекомунікацій';

-- SELECT a.name, COUNT(p.id) AS inside
-- FROM areas a
--          LEFT JOIN places p ON ST_Contains(a.geom, p.geom)
-- GROUP BY a.id, a.name
-- ORDER BY inside DESC, a.name
-- LIMIT 5;

-- Завдання 5. Найближчі об'єкти

SELECT name,
       category,
       ST_Distance(
               geom,
               ST_GeogFromText('POINT(30.47708 50.42891)')
       ) AS distance_m
FROM places
WHERE category = 'магазин'
ORDER BY geom <-> ST_GeogFromText('POINT(30.47708 50.42891)')
LIMIT 5;

-- Завдання 6. Просторовий індекс

DROP TABLE IF EXISTS pings;

SELECT setseed(0.14);

CREATE TABLE pings AS
SELECT i AS id,
       ST_SetSRID(
               ST_MakePoint(
                       30.455 + random() * 0.045,
                       50.415 + random() * 0.030
               ),
               4326
       )::geography AS geom
FROM generate_series(1, 200000) AS i;

ANALYZE pings;

SET jit = off;
SET max_parallel_workers_per_gather = 0;

-- Запит без індексу

EXPLAIN ANALYZE
SELECT COUNT(*)
FROM pings
WHERE ST_DWithin(
      geom,
      ST_GeogFromText('POINT(30.47708 50.42891)'),
      300
);

-- Створення просторового індексу

CREATE INDEX pings_geom_idx ON pings USING gist (geom);

-- Запит з індексом

EXPLAIN ANALYZE
SELECT COUNT(*)
FROM pings
WHERE ST_DWithin(
      geom,
      ST_GeogFromText('POINT(30.47708 50.42891)'),
      300
);

-- Завдання 7. Кластеризація DBSCAN

WITH c AS (
    SELECT ST_ClusterDBSCAN(
           ST_Transform(geom::geometry, 32636),
           eps := 75,
           minpoints := 5
                           ) OVER () AS cluster
    FROM places
    WHERE category IN (
                       'кафе', 'ресторан', 'фастфуд', 'магазин'
        )
)
SELECT COUNT(DISTINCT cluster) AS clusters,
       COUNT(*) FILTER (WHERE cluster IS NULL) AS noise,
       (
           SELECT MAX(n)
           FROM (
                    SELECT COUNT(*) AS n
                    FROM c
                    WHERE cluster IS NOT NULL
                    GROUP BY cluster
                ) AS s
       ) AS biggest
FROM c;

-- Завдання 8. Площа методом Монте-Карло

WITH park AS (
    SELECT geom
    FROM areas
    WHERE name = 'Парк Супутник'
),
     box AS (
         SELECT ST_Envelope(geom) AS env
         FROM park
     ),
     params(n) AS (
         VALUES (1000), (10000), (100000)
     ),
     pts AS MATERIALIZED (
         SELECT n,
                run,
                ST_SetSRID(
                        ST_MakePoint(
                                ST_XMin(env) + random() *
                                               (ST_XMax(env) - ST_XMin(env)),
                                ST_YMin(env) + random() *
                                               (ST_YMax(env) - ST_YMin(env))
                        ),
                        4326
                ) AS p
         FROM box
                  CROSS JOIN params
                  CROSS JOIN generate_series(1, 3) AS run
                  CROSS JOIN LATERAL generate_series(1, n)
     )
SELECT n AS points,
       run,
       ROUND(
                       COUNT(*) FILTER (
                   WHERE ST_Contains(park.geom, pts.p)
                   )::numeric / COUNT(*) *
                       (SELECT ST_Area(env::geography) FROM box)
       ) AS area_monte_carlo_m2,
       ROUND(ST_Area(park.geom::geography)) AS area_exact_m2
FROM pts
         CROSS JOIN park
GROUP BY n, run, park.geom
ORDER BY n, run;