\echo '=== ANTES: sem indices ==='
DROP INDEX IF EXISTS idx_reservation_user_status;
DROP INDEX IF EXISTS idx_reservation_room_day;
ANALYZE reservation;

\echo '--- Consulta A: historico do usuario 7 ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM v_user_reservations WHERE user_id = 7 AND status = 'DONE';

\echo '--- Consulta B: agenda da sala 5 em 2026-03-10 ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM v_daily_agenda WHERE room_id = 5 AND reservation_date = '2026-03-10';

\echo '=== DEPOIS: com indices ==='
CREATE INDEX idx_reservation_user_status
  ON reservation (user_id, status);
CREATE INDEX idx_reservation_room_day
  ON reservation (room_id, ((lower(period) AT TIME ZONE 'America/Recife')::date));
ANALYZE reservation;

\echo '--- Consulta A: historico do usuario 7 ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM v_user_reservations WHERE user_id = 7 AND status = 'DONE';

\echo '--- Consulta B: agenda da sala 5 em 2026-03-10 ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM v_daily_agenda WHERE room_id = 5 AND reservation_date = '2026-03-10';
