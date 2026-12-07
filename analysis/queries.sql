-- Q1. JOIN: equipamentos de cada sala, com a quantidade.
-- Pergunta: o que existe em cada sala? Une room, room_equipment (N:N) e equipment.
SELECT rm.name AS room, rm.type AS room_type, e.name AS equipment, re.quantity
FROM room rm
JOIN room_equipment re ON re.room_id = rm.id
JOIN equipment e       ON e.id = re.equipment_id
ORDER BY rm.name, e.name;

-- Q2. GROUP BY + HAVING: salas com taxa de cancelamento acima de 10%.
-- Pergunta: em quais salas o cancelamento é mais frequente? O HAVING filtra
-- depois do agrupamento (o WHERE filtra antes); FILTER conta só as canceladas.
SELECT rm.name AS room,
       COUNT(*) AS total_reservations,
       COUNT(*) FILTER (WHERE r.status = 'CANCELLED') AS cancelled,
       ROUND(100.0 * COUNT(*) FILTER (WHERE r.status = 'CANCELLED') / COUNT(*), 2) AS cancellation_pct
FROM reservation r
JOIN room rm ON rm.id = r.room_id
GROUP BY rm.id, rm.name
HAVING 100.0 * COUNT(*) FILTER (WHERE r.status = 'CANCELLED') / COUNT(*) > 10
ORDER BY cancellation_pct DESC;

-- Q3. Subconsulta (NOT EXISTS, correlacionada): usuários sem reserva ativa futura.
-- Pergunta: quem ainda não usou nenhuma das vagas do limite de reservas?
-- NOT EXISTS, ao contrário de NOT IN, não se confunde com valores NULL.
SELECT u.id, u.name, u.type
FROM app_user u
WHERE NOT EXISTS (
  SELECT 1
  FROM reservation r
  WHERE r.user_id = u.id AND r.status = 'ACTIVE' AND lower(r.period) > now()
)
ORDER BY u.id
LIMIT 15;

-- Q4. CTE: salas com horas reservadas acima da média de todas as salas.
-- Pergunta: quais salas são mais usadas que a média? A CTE calcula as horas por
-- sala uma vez e é reaproveitada para a média e para o filtro.
WITH hours_per_room AS (
  SELECT room_id,
         SUM(EXTRACT(EPOCH FROM (upper(period) - lower(period))) / 3600.0) AS total_hours
  FROM reservation
  WHERE status IN ('ACTIVE', 'DONE')
  GROUP BY room_id
)
SELECT rm.name AS room,
       ROUND(h.total_hours, 1) AS total_hours,
       ROUND(h.total_hours - (SELECT AVG(total_hours) FROM hours_per_room), 1) AS above_average
FROM hours_per_room h
JOIN room rm ON rm.id = h.room_id
WHERE h.total_hours > (SELECT AVG(total_hours) FROM hours_per_room)
ORDER BY h.total_hours DESC;

-- Q5. Window function (RANK): as 3 salas mais ocupadas de cada mês.
-- Pergunta: quem lidera a ocupação mês a mês? PARTITION BY reinicia o ranking
-- a cada mês; RANK dá a mesma posição a empates. A subconsulta externa existe
-- porque o WHERE não enxerga o resultado de uma window function.
SELECT month, rank_in_month, room_name, occupancy_pct
FROM (
  SELECT month, room_name, occupancy_pct,
         RANK() OVER (PARTITION BY month ORDER BY occupancy_pct DESC) AS rank_in_month
  FROM mv_monthly_occupancy
) ranked
WHERE rank_in_month <= 3
ORDER BY month, rank_in_month;
