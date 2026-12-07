#!/bin/bash
# Demonstracao de concorrencia com terminais REAIS e capturas de tela reais.
#
# Para cada cenario abre tres janelas kitty no workspace 1 do Hyprland (monitor HDMI-A-3):
#   SESSAO A (app_reservas)  | SESSAO B (app_reservas)
#   MONITOR  (xarope via peer para pg_stat_activity/pg_locks; app_reservas para a agenda final)
# Cada janela roda analysis/concurrency_session.sh. O orquestrador sincroniza o inicio (T0),
# captura o monitor com grim em T0+4.8s (B bloqueada) e T0+9s (estado final) e fecha as janelas.
#
# Uso:  APP_PGPASSWORD=<senha da role app_reservas> ./analysis/concurrency.sh
#
# Requisitos: Hyprland (hyprctl), kitty, grim, psql. Workspace 1 visivel e vazio no monitor $OUTPUT.
# Dados de teste: usuarios 21-23, salas 6-9, 12 a 15/01/2027.
# Saidas: docs/concurrency/cenarioN-1-bloqueio.png, cenarioN-2-final.png, concurrency-log.txt
# Ao final cancela (cancel_reservation, como app_reservas) as reservas de teste ativas.

set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO"

: "${APP_PGPASSWORD:?defina APP_PGPASSWORD com a senha da role app_reservas}"
export PGPASSWORD="$APP_PGPASSWORD"
OUTPUT=${OUTPUT:-HDMI-A-3}   # monitor onde o workspace 1 esta visivel
WS=${WS:-1}
OUT_DIR=docs/concurrency
LOG="$OUT_DIR/concurrency-log.txt"
mkdir -p "$OUT_DIR"
TMP=$(mktemp -d)
# fecha as janelas de teste (pelo endereco do Hyprland; o titulo e cc-sessao-*)
close_wins() {
  hyprctl clients -j | python3 -c 'import json,sys; [print(c["address"]) for c in json.load(sys.stdin) if c["title"].startswith("cc-sessao-")]' \
    | while read -r a; do hyprctl dispatch closewindow "address:$a" > /dev/null; done
}
trap 'close_wins 2>/dev/null; rm -rf "$TMP"' EXIT

app_psql() { psql -X -q -h localhost -U app_reservas -d reservas "$@"; }
log() { printf '%s\n' "$*" | tee -a "$LOG"; }

if ! app_psql -Atc "SELECT 1" > /dev/null 2>"$TMP/err"; then
  echo "Falha ao conectar como app_reservas: $(cat "$TMP/err")" >&2; exit 1
fi

cleanup() {
  log "===== LIMPEZA ($1): cancelando reservas de teste ativas ====="
  app_psql -Atc "
    SELECT user_id || ' ' || reservation_id FROM v_user_reservations
    WHERE user_id IN (21, 22, 23) AND status = 'ACTIVE'
      AND starts_at >= '2027-01-12 00:00-03' AND starts_at < '2027-01-16 00:00-03'
    ORDER BY reservation_id" > "$TMP/ids"
  [ -s "$TMP/ids" ] || log "(nenhuma reserva de teste ativa)"
  while read -r uid rid; do
    app_psql -Atc "SELECT cancel_reservation($rid, $uid)" > /dev/null 2>"$TMP/err" \
      && log "cancel_reservation($rid, $uid) -> OK" \
      || log "cancel_reservation($rid, $uid) -> ERRO: $(cat "$TMP/err")"
  done < "$TMP/ids"
  log ""
}

# abre uma janela kitty flutuante no workspace de teste
open_win() { # $1 sessao, $2 cenario, $3 ctl, $4 x, $5 y, $6 w, $7 h
  hyprctl dispatch exec "[workspace $WS silent; float; size $6 $7; move $4 $5; opacity 1.0 override 1.0 override] \
kitty --title cc-sessao-$1 -o font_size=9 -o background_opacity=1 -o background=#1c1c22 \
-o remember_window_size=no bash $REPO/analysis/concurrency_session.sh $1 $2 $3" > /dev/null
}

wait_files() { # espera ate todos os arquivos existirem (timeout 30s)
  local i; for i in $(seq 600); do
    local ok=1; for f in "$@"; do [ -e "$f" ] || ok=0; done
    [ $ok = 1 ] && return 0; sleep 0.05
  done
  echo "timeout esperando $*" >&2; return 1
}

at() { # dorme ate T0 + $1 segundos
  sleep "$(awk -v t0="$T0" -v o="$1" -v now="$(date +%s.%N)" 'BEGIN{x=t0+o-now; print (x>0?x:0)}')"
}

run_scenario() {
  local n=$1 desc=$2
  local ctl="$TMP/c$n"; mkdir -p "$ctl"; chmod 700 "$ctl"
  ( umask 077; printf 'APP_PGPASSWORD=%q\n' "$APP_PGPASSWORD" > "$ctl/env" )
  : > "$ctl/go"

  log "===== CENARIO $n: $desc ====="
  open_win A   "$n" "$ctl"   5   5  952 440
  open_win B   "$n" "$ctl" 963   5  952 440
  open_win MON "$n" "$ctl"   5 455 1910 620
  wait_files "$ctl/ready-A" "$ctl/ready-B" "$ctl/ready-MON" || return 1
  sleep 0.5                       # deixa as janelas terminarem de desenhar
  T0=$(date +%s.%N); echo "$T0" > "$ctl/go"
  log "T0 = $(date -d "@$T0" +%T.%3N)"

  at 4.8; grim -o "$OUTPUT" "$OUT_DIR/cenario$n-1-bloqueio.png"
  log "captura cenario$n-1-bloqueio.png as $(date +%T.%3N)"
  wait_files "$ctl/done-A" "$ctl/done-B" "$ctl/done-MON" || return 1
  sleep 0.5
  grim -o "$OUTPUT" "$OUT_DIR/cenario$n-2-final.png"
  log "captura cenario$n-2-final.png as $(date +%T.%3N)"
  close_wins; sleep 0.5

  # log consolidado: as tres janelas intercaladas pelo horario
  log ""
  for s in A B MON; do sed "s/^\(\S*\)  /\1 [$s] /" "$ctl/$s.log"; done | sort -s -k1,1 | tee -a "$LOG"
  log ""
}

: > "$LOG"
log "Demonstracao de concorrencia (terminais reais) - banco reservas - $(date '+%F %T %Z')"
log "PostgreSQL: $(psql -X -d reservas -Atc 'SELECT version()')"
log "A e B: app_reservas (TCP localhost). MONITOR: xarope (peer) para pg_stat_activity/pg_locks."
log ""
cleanup inicio
run_scenario 1 "conflito de sala, A faz COMMIT"
run_scenario 2 "conflito de sala, A faz ROLLBACK"
run_scenario 3 "limite de 2 reservas futuras por usuario"
cleanup fim
