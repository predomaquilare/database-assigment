CREATE INDEX IF NOT EXISTS idx_reservation_user_status
  ON reservation (user_id, status);

CREATE INDEX IF NOT EXISTS idx_reservation_room_day
  ON reservation (room_id, ((lower(period) AT TIME ZONE 'America/Recife')::date));

ANALYZE reservation;
