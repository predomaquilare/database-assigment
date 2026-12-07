CREATE OR REPLACE FUNCTION fn_audit_reservation()
RETURNS TRIGGER AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO reservation_log (reservation_id, action, new_data)
    VALUES (NEW.id, 'INSERT', to_jsonb(NEW));

  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO reservation_log (reservation_id, action, old_data, new_data)
    VALUES (
      NEW.id,
      (CASE WHEN OLD.status = 'ACTIVE' AND NEW.status = 'CANCELLED'
            THEN 'CANCEL' ELSE 'UPDATE' END)::reservation_action,
      to_jsonb(OLD),
      to_jsonb(NEW)
    );
  END IF;

  RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_audit_reservation
AFTER INSERT OR UPDATE ON reservation
FOR EACH ROW EXECUTE FUNCTION fn_audit_reservation();

CREATE OR REPLACE FUNCTION fn_validate_reservation()
RETURNS TRIGGER AS $$
DECLARE
  v_active_future INT;
BEGIN
  IF upper(NEW.period) - lower(NEW.period) > INTERVAL '2 hours' THEN
    RAISE EXCEPTION 'Maximum duration of 2 hours exceeded for reservation period.';
  END IF;

  IF NEW.status = 'ACTIVE' AND lower(NEW.period) > now() THEN
    PERFORM 1 FROM app_user WHERE id = NEW.user_id FOR NO KEY UPDATE;

    SELECT COUNT(*) INTO v_active_future
    FROM reservation
    WHERE user_id = NEW.user_id
      AND status = 'ACTIVE'
      AND lower(period) > now()
      AND id <> NEW.id;

    IF v_active_future >= 2 THEN
      RAISE EXCEPTION 'The limit of 2 reservations per user has already been reached.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_validate_reservation
BEFORE INSERT OR UPDATE ON reservation
FOR EACH ROW EXECUTE FUNCTION fn_validate_reservation();
