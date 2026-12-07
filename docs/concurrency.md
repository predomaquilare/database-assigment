# Demonstração de concorrência: duas sessões simultâneas

## Objetivo

Mostrar, com duas sessões reais e simultâneas no PostgreSQL 14, que as regras de negócio
da tabela `reservation` continuam corretas sob concorrência, e não só em execução sequencial:

- **sem sobreposição de reservas na mesma sala**: constraint `EXCLUDE no_overlap`
  (`room_id WITH =, period WITH &&`, só para `status = 'ACTIVE'`);
- **no máximo 2 reservas ativas futuras por usuário**: trigger `BEFORE` `fn_validate_reservation`,
  que trava a linha do usuário em `app_user` com `FOR NO KEY UPDATE` antes de contar as reservas.

A sessão A abre uma transação, cria a reserva e a mantém aberta por 6 s. A sessão B tenta,
nesse intervalo, uma operação conflitante. Mostramos que B **fica bloqueada** até A terminar e
que, depois disso, recebe o resultado correto.

## Como foi feito

Cada cenário roda em **três janelas de terminal reais** (kitty), abertas lado a lado no
workspace 1 do Hyprland, cada uma com sua própria conexão `psql`:

| Janela | Conexão | Papel |
|---|---|---|
| SESSAO A (acima, à esquerda) | `app_reservas` (`psql -h localhost -U app_reservas -d reservas`) | abre a transação e a segura por 6 s |
| SESSAO B (acima, à direita) | `app_reservas` | tenta a operação conflitante 2 s depois de A |
| MONITOR (embaixo) | `xarope`, superusuário via peer (`psql -d reservas`); `app_reservas` para a agenda final | lê `pg_stat_activity` e `pg_locks` enquanto B está bloqueada; depois mostra a `v_daily_agenda` |

- O `psql` roda com `-e`, que mostra cada comando enviado ao servidor, e `\timing on`. O tempo
  que B passa no `create_reservation` (linha `Time:` da janela B) é o tempo de bloqueio.
- Cada linha recebe o horário (ms) em que apareceu na janela.
- Linha do tempo: as três janelas esperam um sinal comum (T0). A começa em T0, B em T0+2 s e o
  monitor consulta em T0+4 s. A termina (COMMIT/ROLLBACK) em ≈T0+6 s, e o monitor lê a agenda
  em T0+7 s.
- **Capturas de tela reais**: o orquestrador fotografa o monitor HDMI-A-3 (onde fica o
  workspace 1) com `grim` duas vezes por cenário. A primeira é em T0+4,8 s, com B bloqueada e a
  saída do monitor na tela. A segunda é logo depois de as três sessões terminarem. As imagens são
  capturas da tela, sem nenhuma edição.
- A saída de cada janela também vai para `docs/concurrency/concurrency-log.txt`, intercalada
  pelo horário. Os trechos citados abaixo foram copiados desse log.
- Dados de teste: usuários 21, 22 e 23, salas 6 a 9, dias 12 a 15/01/2027 (`-03`). Antes da
  execução, conferi como `xarope` que nenhum deles tinha reserva ativa futura nesses dias e salas.
- O script é idempotente. No início, cancela sobras de execuções anteriores. No fim, cancela via
  `cancel_reservation` (como `app_reservas`) as reservas de teste que ficaram ativas.

Para reproduzir (Hyprland com kitty e grim; o workspace 1 precisa estar visível e vazio no
monitor `HDMI-A-3`, que pode ser trocado com `OUTPUT=...`):

```bash
APP_PGPASSWORD=<senha da role app_reservas> ./analysis/concurrency.sh
```

| Arquivo | Conteúdo |
|---|---|
| `analysis/concurrency.sh` | orquestrador: abre as janelas, sincroniza, captura a tela, consolida o log e faz a limpeza |
| `analysis/concurrency_session.sh` | o que roda dentro de cada janela (sessão A, B ou monitor) |
| `docs/concurrency/concurrency-log.txt` | saída bruta das três janelas, com horários |
| `docs/concurrency/cenarioN-1-bloqueio.png` | captura com B bloqueada (N = 1, 2, 3) |
| `docs/concurrency/cenarioN-2-final.png` | captura com o resultado final (N = 1, 2, 3) |

Resultados da execução de 07/12/2026 às 07:33:33 (-03), no PostgreSQL 14.24.

---

## Cenário 1: conflito de sala, A faz COMMIT

### Roteiro

| t | Sessão | Comando |
|---|---|---|
| T0 | A | `BEGIN;` |
| T0 | A | `SELECT create_reservation(21, 6, '2027-01-12 09:00-03', '2027-01-12 11:00-03');` |
| T0 | A | `SELECT pg_sleep(6);` (segura a transação aberta) |
| T0+2 s | B | `SELECT create_reservation(22, 6, '2027-01-12 10:00-03', '2027-01-12 12:00-03');` (autocommit, outro usuário, mesma sala, 10h–11h sobreposto) |
| T0+4 s | MON | `pg_stat_activity` e `pg_locks` (como xarope) |
| ≈T0+6 s | A | `COMMIT;` |
| T0+7 s | MON | `v_daily_agenda` da sala 6 em 12/01/2027 (como app_reservas) |

**Esperado:** B bloqueia até o COMMIT de A e então recebe `Time conflict: ...`.

### Resultado observado

A cria a reserva `12027` às 07:33:34.167. B envia o `create_reservation` às 07:33:36.163 e não
recebe resposta. Leitura do monitor às 07:33:38:

```
  pid   |   usename    | state  | wait_event_type |  wait_event   | blocked_by |                            query
--------+--------------+--------+-----------------+---------------+------------+--------------------------------------------------------------
 213141 | app_reservas | active | Timeout         | PgSleep       | {}         | SELECT pg_sleep(6)
 213161 | app_reservas | active | Lock            | transactionid | {213141}   | SELECT create_reservation(22, 6, '2027-01-12 10:00-03', '202

  pid   |   locktype    | relation | page | tuple | xid  |     mode      | granted
--------+---------------+----------+------+-------+------+---------------+---------
 213141 | transactionid |          |      |       | 1408 | ExclusiveLock | t
 213161 | transactionid |          |      |       | 1410 | ExclusiveLock | t
 213161 | transactionid |          |      |       | 1411 | ExclusiveLock | t
 213161 | transactionid |          |      |       | 1408 | ShareLock     | f
```

B (pid 213161) está com `wait_event_type = Lock` / `transactionid`, bloqueada por A
(pid 213141). Em `pg_locks`, B pede `ShareLock` no xid 1408 de A e ainda não o obteve
(`granted = f`). É assim que a verificação do índice GiST do `EXCLUDE` espera uma transação
concorrente ainda não decidida que inseriu uma linha conflitante. (B tem dois xids próprios,
1410 e 1411, porque o bloco `EXCEPTION` de `create_reservation` abre uma subtransação.)

```
07:33:40.167 [A] Time: 6002.119 ms (00:06.002)          <- fim do pg_sleep
07:33:40.172 [A] COMMIT
07:33:40.172 [B] ERROR:  Time conflict: the room is already reserved during part of this period.
07:33:40.176 [B] Time: 4009.834 ms (00:04.010)          <- tempo de B dentro do create_reservation
```

Estado final (`v_daily_agenda`, sala 6, 12/01/2027): só a reserva de A.

```
 reservation_id | room_name |       starts_at        |        ends_at         | user_name | status
          12027 | Sala 06   | 2027-01-12 09:00:00-03 | 2027-01-12 11:00:00-03 | Aluno 21  | ACTIVE
```

**Conforme o esperado:** B ficou bloqueada por **4,010 s** e recebeu o erro de conflito no mesmo
milissegundo do COMMIT de A.

![Cenário 1: B bloqueada](concurrency/cenario1-1-bloqueio.png)
![Cenário 1: resultado final](concurrency/cenario1-2-final.png)

---

## Cenário 2: conflito de sala, A faz ROLLBACK

### Roteiro

| t | Sessão | Comando |
|---|---|---|
| T0 | A | `BEGIN;` |
| T0 | A | `SELECT create_reservation(21, 6, '2027-01-13 09:00-03', '2027-01-13 11:00-03');` |
| T0 | A | `SELECT pg_sleep(6);` |
| T0+2 s | B | `SELECT create_reservation(22, 6, '2027-01-13 10:00-03', '2027-01-13 12:00-03');` (autocommit) |
| T0+4 s | MON | `pg_stat_activity` e `pg_locks` |
| ≈T0+6 s | A | `ROLLBACK;` |
| T0+7 s | MON | `v_daily_agenda` da sala 6 em 13/01/2027 |

**Esperado:** B bloqueia e, depois do ROLLBACK de A, consegue criar a reserva.

### Resultado observado

A cria a reserva `12029` (ainda não confirmada) às 07:33:43.827. B envia o pedido às
07:33:45.799. Leitura do monitor às 07:33:47:

```
  pid   |   usename    | state  | wait_event_type |  wait_event   | blocked_by |                            query
--------+--------------+--------+-----------------+---------------+------------+--------------------------------------------------------------
 213593 | app_reservas | active | Timeout         | PgSleep       | {}         | SELECT pg_sleep(6)
 213613 | app_reservas | active | Lock            | transactionid | {213593}   | SELECT create_reservation(22, 6, '2027-01-13 10:00-03', '202

 213613 | transactionid |          |      |       | 1412 | ShareLock     | f      <- B esperando o xid 1412 de A
```

```
07:33:49.836 [A] ROLLBACK
07:33:49.842 [B]           12030                         <- reservation_id criado por B
07:33:49.848 [B] Time: 4039.277 ms (00:04.039)
```

Estado final (`v_daily_agenda`, sala 6, 13/01/2027): só a reserva de B. A reserva 12029 de A
não existe, porque foi desfeita.

```
 reservation_id | room_name |       starts_at        |        ends_at         | user_name | status
          12030 | Sala 06   | 2027-01-13 10:00:00-03 | 2027-01-13 12:00:00-03 | Aluno 22  | ACTIVE
```

**Conforme o esperado:** B ficou bloqueada por **4,039 s**. Como A não confirmou, B refez a
verificação, não encontrou conflito e criou a reserva 12030. Ou seja: o banco não rejeita B só
porque havia uma reserva conflitante *em andamento*. Ele espera o desfecho de A.

![Cenário 2: B bloqueada](concurrency/cenario2-1-bloqueio.png)
![Cenário 2: resultado final](concurrency/cenario2-2-final.png)

---

## Cenário 3: limite de 2 reservas futuras por usuário

### Roteiro

| t | Sessão | Comando |
|---|---|---|
| antes de T0 | B | preparação (autocommit): `SELECT create_reservation(23, 9, '2027-01-14 09:00-03', '2027-01-14 10:00-03');`. O usuário 23 passa a ter 1 reserva ativa futura |
| T0 | A | `BEGIN;` |
| T0 | A | `SELECT create_reservation(23, 7, '2027-01-15 09:00-03', '2027-01-15 10:00-03');` |
| T0 | A | `SELECT pg_sleep(6);` |
| T0+2 s | B | `SELECT create_reservation(23, 8, '2027-01-15 09:00-03', '2027-01-15 10:00-03');` (mesmo usuário, **outra sala**, mesmo horário) |
| T0+4 s | MON | `pg_stat_activity` e `pg_locks` |
| ≈T0+6 s | A | `COMMIT;` |
| T0+7 s | MON | `v_daily_agenda` das salas 7 e 8 em 15/01/2027 + contagem de reservas ativas futuras do usuário 23 |

A preparação roda na janela B, que de resto fica quase vazia. É um comando separado, já
confirmado antes de T0, e não faz parte da corrida. As salas de A e B são diferentes, então o
`EXCLUDE` não está envolvido. Sem lock na linha do usuário, as duas sessões contariam
"1 reserva" ao mesmo tempo, as duas passariam no limite e o usuário terminaria com 3 reservas.

**Esperado:** B bloqueia por causa do `FOR NO KEY UPDATE` na linha do usuário e, após o COMMIT
de A, recebe `The limit of 2 reservations per user has already been reached.`

### Resultado observado

Na preparação, o usuário 23 recebe a reserva `12031` (contagem = 1). A cria a reserva `12032`
às 07:33:53.508. B envia o pedido às 07:33:55.472. Leitura do monitor às 07:33:57:

```
  pid   |   usename    | state  | wait_event_type |  wait_event   | blocked_by |                            query
--------+--------------+--------+-----------------+---------------+------------+--------------------------------------------------------------
 214083 | app_reservas | active | Timeout         | PgSleep       | {}         | SELECT pg_sleep(6)
 214105 | app_reservas | active | Lock            | transactionid | {214083}   | SELECT create_reservation(23, 8, '2027-01-15 09:00-03', '202

  pid   |   locktype    | relation | page | tuple | xid  |     mode      | granted
--------+---------------+----------+------+-------+------+---------------+---------
 214083 | transactionid |          |      |       | 1418 | ExclusiveLock | t
 214105 | tuple         | app_user |    0 |    23 |      | ExclusiveLock | t
 214105 | transactionid |          |      |       | 1418 | ShareLock     | f
```

O `wait_event` também aparece como `transactionid`, como nos cenários 1 e 2. É assim que o
PostgreSQL implementa a espera por lock de linha: quem espera pega o lock da **tupla** e então
aguarda o xid de quem tem a linha travada. O `pg_locks` mostra que o objeto disputado é a tupla
`(0,23)` de **`app_user`**, isto é, a linha do usuário 23 travada pelo `FOR NO KEY UPDATE` do
trigger de A. Não é a tabela `reservation` nem o `EXCLUDE`.

```
07:33:59.511 [A] Time: 6006.405 ms (00:06.006)
07:33:59.514 [B] ERROR:  The limit of 2 reservations per user has already been reached.
07:33:59.515 [A] COMMIT
07:33:59.516 [B] CONTEXT:  PL/pgSQL function fn_validate_reservation() line 20 at RAISE
07:33:59.524 [B] Time: 4043.535 ms (00:04.044)
```

(O erro de B aparece 1 ms antes da linha `COMMIT` de A só porque essa linha é a confirmação que
o psql de A imprime depois de o COMMIT retornar. B foi liberada pelo próprio COMMIT.)

Estado final: sala 7 com a reserva 12032 de A, sala 8 vazia e o usuário 23 com exatamente
2 reservas ativas futuras.

```
 reservation_id | room_name |       starts_at        |        ends_at         | user_name | status
          12032 | Sala 07   | 2027-01-15 09:00:00-03 | 2027-01-15 10:00:00-03 | Aluno 23  | ACTIVE
(1 row)
 reservas_ativas_futuras_usuario_23 = 2
```

**Conforme o esperado:** B ficou bloqueada por **4,044 s** e, ao ser liberada, recontou as
reservas (já vendo a de A) e foi rejeitada pelo limite.

![Cenário 3: B bloqueada](concurrency/cenario3-1-bloqueio.png)
![Cenário 3: resultado final](concurrency/cenario3-2-final.png)

---

## Resumo

| Cenário | Bloqueio de B | O que B esperava | Resultado de B | Esperado? |
|---|---|---|---|---|
| 1. Sala, A faz COMMIT | 4,010 s | `Lock` / `transactionid` (xid 1408 de A) | `Time conflict: ...` | sim |
| 2. Sala, A faz ROLLBACK | 4,039 s | `Lock` / `transactionid` (xid 1412 de A) | reserva 12030 criada | sim |
| 3. Limite por usuário | 4,044 s | `Lock` / `transactionid` + tupla `app_user (0,23)` | `The limit of 2 reservations ...` | sim |

Nenhum resultado divergiu do esperado. O bloqueio de ~4 s bate com o desenho do teste: B começa
2 s depois de A, e A segura a transação por 6 s.

Limpeza: ao fim, o script cancelou via `cancel_reservation`, como `app_reservas`, as reservas
12027, 12030, 12031 e 12032. Depois disso, a consulta como `xarope` não encontra nenhuma reserva
ativa futura dos usuários 21 a 23.

## Conclusão

Sem as proteções do banco, as duas corridas seriam do tipo "verifica e depois insere". Em
`READ COMMITTED`, cada sessão não enxerga o INSERT ainda não confirmado da outra. Então as duas
passariam na verificação e gravariam dados inválidos: duas reservas sobrepostas na mesma sala, ou
3 reservas futuras para o mesmo usuário.

- **`EXCLUDE no_overlap`**: a unicidade fica no índice GiST, não em um `SELECT` prévio. Ao
  inserir, o PostgreSQL procura no índice tuplas conflitantes, *inclusive de transações ainda não
  confirmadas*. Se encontra uma, espera o desfecho dessa transação (`ShareLock` no xid dela). Com
  COMMIT, a sessão gera `exclusion_violation`, que `create_reservation` traduz para
  "Time conflict" (cenário 1). Com ROLLBACK, a tupla deixa de valer e a inserção segue
  (cenário 2). Não existe janela entre verificar e inserir.
- **`FOR NO KEY UPDATE` na linha de `app_user`**: a contagem de reservas não está em nenhuma
  constraint, então o trigger cria um ponto de serialização por usuário. Quem trava a linha
  primeiro faz a contagem e o INSERT. A segunda sessão do mesmo usuário espera esse lock até a
  primeira terminar. Depois disso, a contagem é feita por um novo comando, com snapshot novo, e
  enxerga a reserva já confirmada (cenário 3). O modo `NO KEY UPDATE` não conflita com o
  `FOR KEY SHARE`, que é o lock que o INSERT em `reservation` usa para validar `user_id`. Por
  isso a serialização se limita ao trigger do mesmo usuário, e outros usuários não são afetados.

O custo nos dois casos é um bloqueio curto, que dura apenas o tempo da transação concorrente. Em
troca, as regras de negócio valem mesmo sob concorrência real.
