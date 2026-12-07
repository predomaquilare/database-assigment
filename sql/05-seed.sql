INSERT INTO app_user (name, registration, email, type)
SELECT
  CASE WHEN i <= 40 THEN 'Aluno ' ELSE 'Professor ' END || i,
  '2026' || LPAD(i::text, 4, '0'),
  'user' || i || '@ufpb.br',
  (CASE WHEN i <= 40 THEN 'STUDENT' ELSE 'TEACHER' END)::user_type
FROM generate_series(1, 50) AS i;

INSERT INTO room (name, type, capacity)
SELECT
  CASE WHEN i = 12     THEN 'Auditorio Central'
       WHEN i % 4 = 0  THEN 'Lab ' || LPAD(i::text, 2, '0')
       ELSE                 'Sala ' || LPAD(i::text, 2, '0') END,
  (CASE WHEN i = 12     THEN 'AUDITORIUM'
        WHEN i % 4 = 0  THEN 'LABORATORY'
        ELSE                 'CLASSROOM' END)::room_type,
  CASE WHEN i = 12 THEN 200 ELSE 20 + (i * 5) % 40 END
FROM generate_series(1, 12) AS i;

INSERT INTO equipment (name, description) VALUES
  ('Projector',              'Ceiling-mounted HD projector'),
  ('Computers',              'Desktop computers for students'),
  ('Interactive whiteboard', NULL),
  ('Air conditioning',       NULL),
  ('Sound system',           'Microphones and speakers');

INSERT INTO room_equipment (room_id, equipment_id, quantity)
SELECT rm.id, e.id, (rm.id % 5) + 1
FROM room rm
CROSS JOIN equipment e
WHERE (rm.id + e.id) % 2 = 0;

INSERT INTO reservation (user_id, room_id, period, status)
SELECT
  x.user_id,
  rm.id,
  tstzrange(x.start_ts, x.start_ts + make_interval(hours => x.dur_h), '[)'),
  x.st::reservation_status
FROM room rm
CROSS JOIN generate_series(0, 249) AS d(n)
CROSS JOIN (VALUES (8), (10), (14), (16)) AS h(hr)
CROSS JOIN LATERAL (
  SELECT
    ((DATE '2026-01-01' + d.n) + make_interval(hours => h.hr)) AT TIME ZONE 'America/Recife' AS start_ts,
    CASE WHEN random() < 0.2 + 0.05 * rm.id THEN 2 ELSE 1 END                                 AS dur_h,
    1 + floor(random() * 50)::int                                                             AS user_id,
    CASE WHEN random() < 0.9 THEN 'DONE' ELSE 'CANCELLED' END                                 AS st
) x;

DO $$
DECLARE
  d0 TIMESTAMPTZ := date_trunc('day', now());
BEGIN
  PERFORM create_reservation(1, 1, d0 + INTERVAL '2 days 9 hours',  d0 + INTERVAL '2 days 11 hours');
  PERFORM create_reservation(1, 2, d0 + INTERVAL '3 days 9 hours',  d0 + INTERVAL '3 days 11 hours');
  PERFORM create_reservation(2, 1, d0 + INTERVAL '2 days 14 hours', d0 + INTERVAL '2 days 16 hours');
END;
$$;

REFRESH MATERIALIZED VIEW mv_monthly_occupancy;
ANALYZE;
