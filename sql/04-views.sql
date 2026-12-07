CREATE OR REPLACE VIEW v_daily_agenda AS
SELECT
  r.id                                                   AS reservation_id,
  rm.id                                                  AS room_id,
  rm.name                                                AS room_name,
  (lower(r.period) AT TIME ZONE 'America/Recife')::date  AS reservation_date,
  lower(r.period)                                        AS starts_at,
  upper(r.period)                                        AS ends_at,
  u.name                                                 AS user_name,
  u.registration                                         AS user_registration,
  r.status                                               AS status
FROM reservation r
JOIN room     rm ON rm.id = r.room_id
JOIN app_user u  ON u.id  = r.user_id
WHERE r.status IN ('ACTIVE', 'DONE');


CREATE OR REPLACE VIEW v_user_reservations AS
SELECT
  u.id            AS user_id,
  u.name          AS user_name,
  u.registration  AS user_registration,
  r.id            AS reservation_id,
  rm.name         AS room_name,
  lower(r.period) AS starts_at,
  upper(r.period) AS ends_at,
  r.status        AS status,
  r.created_at    AS created_at
FROM app_user u
JOIN reservation r ON r.user_id = u.id
JOIN room rm       ON rm.id = r.room_id;


CREATE MATERIALIZED VIEW mv_monthly_occupancy AS
WITH months AS (
  SELECT DISTINCT
    date_trunc('month', lower(period) AT TIME ZONE 'America/Recife')::date AS month
  FROM reservation
  WHERE status IN ('ACTIVE', 'DONE')
)
SELECT
  rm.id                       AS room_id,
  rm.name                     AS room_name,
  rm.type                     AS room_type,
  m.month                     AS month,
  COUNT(x.id)                 AS total_reservations,
  occupancy_rate(rm.id, m.month) AS occupancy_pct
FROM room rm
CROSS JOIN months m
LEFT JOIN reservation x
  ON  x.room_id = rm.id
  AND x.status IN ('ACTIVE', 'DONE')
  AND date_trunc('month', lower(x.period) AT TIME ZONE 'America/Recife')::date = m.month
GROUP BY rm.id, rm.name, rm.type, m.month;
