CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE TYPE user_type AS ENUM ('STUDENT', 'TEACHER');
CREATE TYPE room_type AS ENUM ('CLASSROOM', 'LABORATORY', 'AUDITORIUM');
CREATE TYPE reservation_status AS ENUM ('ACTIVE', 'CANCELLED', 'DONE');
CREATE TYPE reservation_action AS ENUM ('INSERT', 'UPDATE', 'CANCEL');

CREATE TABLE app_user (
  id            SERIAL                PRIMARY KEY,
  name          TEXT                  NOT NULL,
  registration  VARCHAR(11)           NOT NULL UNIQUE,
  email         VARCHAR(255)          NOT NULL UNIQUE,
  type          user_type             NOT NULL
);


CREATE TABLE room (
  id            SERIAL                PRIMARY KEY,
  name          TEXT                  NOT NULL UNIQUE,
  type          room_type             NOT NULL,
  capacity      INT                   NOT NULL CHECK (capacity > 0)
);

CREATE TABLE equipment (
  id            SERIAL                PRIMARY KEY,
  name          TEXT                  NOT NULL UNIQUE,
  description   TEXT
);

CREATE TABLE room_equipment (
  room_id       INT                   NOT NULL REFERENCES room(id)      ON DELETE CASCADE,
  equipment_id  INT                   NOT NULL REFERENCES equipment(id) ON DELETE CASCADE,
  quantity      INT                   NOT NULL DEFAULT 1 CHECK (quantity > 0),
  PRIMARY KEY (room_id, equipment_id)
);

CREATE TABLE reservation (
  id            SERIAL                PRIMARY KEY,
  user_id       INT                   NOT NULL REFERENCES app_user(id) ON DELETE RESTRICT,
  room_id       INT                   NOT NULL REFERENCES room(id)     ON DELETE RESTRICT,
  period        TSTZRANGE             NOT NULL,
  status        reservation_status    NOT NULL DEFAULT 'ACTIVE',
  created_at    TIMESTAMPTZ           NOT NULL DEFAULT NOW(),
  CONSTRAINT valid_period CHECK (NOT isempty(period) AND NOT lower_inf(period) AND NOT upper_inf(period)),
  CONSTRAINT no_overlap EXCLUDE USING GIST (room_id WITH =, period WITH &&) WHERE (status = 'ACTIVE')
);

CREATE TABLE reservation_log (
  id              SERIAL        PRIMARY KEY,
  reservation_id  INT                 NOT NULL REFERENCES reservation(id) ON DELETE RESTRICT,
  action          reservation_action  NOT NULL,
  changed_by      VARCHAR(63)         NOT NULL DEFAULT session_user,
  changed_at      TIMESTAMPTZ         NOT NULL DEFAULT now(),
  old_data        JSONB,
  new_data        JSONB
);
