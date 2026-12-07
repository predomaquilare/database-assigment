#!/bin/bash
# Roda DENTRO de uma janela de terminal aberta por analysis/concurrency.sh.
# Uso: concurrency_session.sh <A|B|MON> <cenario 1|2|3> <dir de controle>
#
# O dir de controle contem:
#   env      -> APP_PGPASSWORD (modo 600)
#   go       -> criado pelo orquestrador com o instante T0 (epoch) quando todas as janelas estao prontas
#   ready-*  -> criado por esta sessao quando esta pronta
#   <sessao>.log -> copia da saida desta janela, com horario, para o log consolidado

ROLE=$1; N=$2; CTL=$3
source "$CTL/env"
DB=reservas

case "$ROLE" in
  A)   TITLE="SESSAO A  |  app_reservas  |  cenario $N" ;;
  B)   TITLE="SESSAO B  |  app_reservas  |  cenario $N" ;;
  MON) TITLE="MONITOR  |  xarope (superusuario, peer) / app_reservas  |  cenario $N" ;;
esac

stamp() { while IFS= read -r l; do printf '%s  %s\n' "$(date +%T.%3N)" "$l"; done; }
out()   { stamp | tee -a "$CTL/$ROLE.log"; }

app_psql() { PGPASSWORD="$APP_PGPASSWORD" stdbuf -oL -eL psql -X -e -h localhost -U app_reservas -d "$DB" 2>&1 | out; }
su_psql()  { stdbuf -oL -eL psql -X -e -d "$DB" 2>&1 | out; }

# espera ate T0 + offset (segundos)
wait_until() { local t0; t0=$(cat "$CTL/go"); local d; d=$(awk -v t0="$t0" -v o="$1" -v now="$(date +%s.%N)" 'BEGIN{x=t0+o-now; print (x>0?x:0)}'); sleep "$d"; }

printf '\e[1;37;44m %s \e[0m\n\n' "$TITLE"

# parametros por cenario
case "$N" in
  1) A_ARGS="21, 6, '2027-01-12 09:00-03', '2027-01-12 11:00-03'"; A_END=COMMIT
     B_ARGS="22, 6, '2027-01-12 10:00-03', '2027-01-12 12:00-03'"
     AGENDA="SELECT reservation_id, room_name, starts_at, ends_at, user_name, status FROM v_daily_agenda WHERE room_id = 6 AND reservation_date = '2027-01-12';" ;;
  2) A_ARGS="21, 6, '2027-01-13 09:00-03', '2027-01-13 11:00-03'"; A_END=ROLLBACK
     B_ARGS="22, 6, '2027-01-13 10:00-03', '2027-01-13 12:00-03'"
     AGENDA="SELECT reservation_id, room_name, starts_at, ends_at, user_name, status FROM v_daily_agenda WHERE room_id = 6 AND reservation_date = '2027-01-13';" ;;
  3) A_ARGS="23, 7, '2027-01-15 09:00-03', '2027-01-15 10:00-03'"; A_END=COMMIT
     B_ARGS="23, 8, '2027-01-15 09:00-03', '2027-01-15 10:00-03'"
     AGENDA="SELECT reservation_id, room_name, starts_at, ends_at, user_name, status FROM v_daily_agenda WHERE room_id IN (7, 8) AND reservation_date = '2027-01-15';
SELECT count(*) AS reservas_ativas_futuras_usuario_23 FROM v_user_reservations WHERE user_id = 23 AND status = 'ACTIVE' AND starts_at > now();" ;;
esac

if [ "$ROLE" = B ] && [ "$N" = 3 ]; then
  echo "-- preparacao, antes de T0 (autocommit): usuario 23 recebe 1 reserva futura" | out
  app_psql <<SQL
SELECT create_reservation(23, 9, '2027-01-14 09:00-03', '2027-01-14 10:00-03') AS reservation_id;
SELECT count(*) AS reservas_ativas_futuras_usuario_23 FROM v_user_reservations WHERE user_id = 23 AND status = 'ACTIVE' AND starts_at > now();
SQL
  echo | out
fi

touch "$CTL/ready-$ROLE"
while [ ! -s "$CTL/go" ]; do sleep 0.05; done

case "$ROLE" in
  A)
    app_psql <<SQL
\\timing on
BEGIN;
SELECT create_reservation($A_ARGS) AS reservation_id;
SELECT pg_sleep(6) \\g /dev/null
$A_END;
SQL
    ;;
  B)
    wait_until 2
    app_psql <<SQL
\\timing on
SELECT create_reservation($B_ARGS) AS reservation_id;
SQL
    ;;
  MON)
    wait_until 4
    echo "-- como xarope: quem esta esperando o que?" | out
    su_psql <<'SQL'
SELECT pid, usename, state, wait_event_type, wait_event,
       pg_blocking_pids(pid) AS blocked_by, left(query, 60) AS query
FROM pg_stat_activity
WHERE datname = current_database() AND usename = 'app_reservas'
ORDER BY backend_start;
SELECT l.pid, l.locktype, l.relation::regclass AS relation, l.page, l.tuple,
       l.transactionid AS xid, l.mode, l.granted
FROM pg_locks l JOIN pg_stat_activity a ON a.pid = l.pid
WHERE a.datname = current_database() AND a.usename = 'app_reservas'
  AND (l.locktype IN ('tuple', 'transactionid') OR NOT l.granted)
ORDER BY l.pid, l.granted DESC, l.locktype;
SQL
    wait_until 7
    echo "-- como app_reservas: estado final" | out
    app_psql <<<"$AGENDA"
    ;;
esac

touch "$CTL/done-$ROLE"
sleep 600   # mantem a janela aberta ate o orquestrador fecha-la
