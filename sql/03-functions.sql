CREATE OR REPLACE FUNCTION create_reservation(
  p_user_id  INT,
  p_room_id  INT,
  p_start    TIMESTAMPTZ,
  p_end      TIMESTAMPTZ
) RETURNS INT AS $$
DECLARE
  v_id INT;
BEGIN
  IF p_start IS NULL OR p_end IS NULL THEN
    RAISE EXCEPTION 'Start and end are required.';
  END IF;

  IF p_start >= p_end THEN
    RAISE EXCEPTION 'Invalid period: the start must be before the end.';
  END IF;

  IF p_start <= now() THEN
    RAISE EXCEPTION 'Cannot create reservations in the past.';
  END IF;

  INSERT INTO reservation (user_id, room_id, period)
  VALUES (p_user_id, p_room_id, tstzrange(p_start, p_end, '[)'))
  RETURNING id INTO v_id;

  RETURN v_id;

EXCEPTION
  WHEN exclusion_violation THEN
    RAISE EXCEPTION 'Time conflict: the room is already reserved during part of this period.';
  WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Unknown user or room.';
END;
$$ LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog;


CREATE OR REPLACE FUNCTION cancel_reservation(
  p_reservation_id  INT,
  p_user_id         INT
) RETURNS VOID AS $$
BEGIN
  UPDATE reservation
  SET status = 'CANCELLED'
  WHERE id = p_reservation_id
    AND user_id = p_user_id
    AND status = 'ACTIVE';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation not found, already cancelled/finished, or owned by another user.';
  END IF;
END;
$$ LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog;


CREATE OR REPLACE FUNCTION occupancy_rate(
  p_room_id  INT,
  p_month    DATE
) RETURNS NUMERIC AS $$
DECLARE
  c_hours_per_day CONSTANT NUMERIC := 12;
  v_first         DATE;
  v_days          INT;
  v_range         TSTZRANGE;
  v_reserved      NUMERIC;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM room WHERE id = p_room_id) THEN
    RAISE EXCEPTION 'Room not found.';
  END IF;

  v_first := date_trunc('month', p_month)::date;
  v_days  := (v_first + INTERVAL '1 month')::date - v_first;
  v_range := tstzrange(
    v_first::timestamp AT TIME ZONE 'America/Recife',
    (v_first + INTERVAL '1 month')::timestamp AT TIME ZONE 'America/Recife',
    '[)'
  );

  SELECT COALESCE(SUM(EXTRACT(EPOCH FROM (upper(i) - lower(i))) / 3600.0), 0)
  INTO v_reserved
  FROM (
    SELECT period * v_range AS i
    FROM reservation
    WHERE room_id = p_room_id
      AND status IN ('ACTIVE', 'DONE')
      AND period && v_range
  ) t;

  RETURN ROUND(v_reserved / (v_days * c_hours_per_day) * 100, 2);
END;
$$ LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog;
