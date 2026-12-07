DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_reservas') THEN
    CREATE ROLE app_reservas LOGIN PASSWORD 'zeppeli';
  ELSE
    ALTER ROLE app_reservas LOGIN PASSWORD 'zeppeli';
  END IF;
END;
$$;

REVOKE CREATE ON SCHEMA public FROM PUBLIC;

REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM PUBLIC, app_reservas;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, app_reservas;

REVOKE ALL ON FUNCTION create_reservation(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC;
REVOKE ALL ON FUNCTION cancel_reservation(INT, INT)                           FROM PUBLIC;
REVOKE ALL ON FUNCTION occupancy_rate(INT, DATE)                              FROM PUBLIC;
REVOKE ALL ON FUNCTION fn_audit_reservation()                                 FROM PUBLIC;
REVOKE ALL ON FUNCTION fn_validate_reservation()                              FROM PUBLIC;

GRANT USAGE ON SCHEMA public TO app_reservas;

GRANT SELECT ON v_daily_agenda, v_user_reservations, mv_monthly_occupancy TO app_reservas;

GRANT EXECUTE ON FUNCTION create_reservation(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ) TO app_reservas;
GRANT EXECUTE ON FUNCTION cancel_reservation(INT, INT)                           TO app_reservas;
GRANT EXECUTE ON FUNCTION occupancy_rate(INT, DATE)                              TO app_reservas;
