# Sistema de Reserva de Salas e Laboratórios

Projeto de Banco de Dados (UFPB). Aplicação de linha de comando em Python que reserva salas e
laboratórios, com **toda a regra de negócio dentro do PostgreSQL**: constraints, triggers,
functions, views, índices e permissões. O app é só uma casca: ele lê views, chama functions e
repassa ao usuário a mensagem de erro que o banco devolver. Ele não valida conflito de horário,
limite de reservas nem duração.

- **Integrante:** Pedro Guerra Trindade Santana (20240111253)
- **SGBD:** PostgreSQL 14 (extensão `btree_gist`)
- **Aplicação:** Python 3 com `psycopg` 3 

## Sumário

1. [Organização dos arquivos](#1-organização-dos-arquivos)
2. [Como executar](#2-como-executar)
3. [Como usar a aplicação](#3-como-usar-a-aplicação)
4. [Modelagem (DER e 3FN)](#4-modelagem-der-e-3fn)
5. [Integridade declarativa](#5-integridade-declarativa)
6. [Programação no banco: triggers e functions](#6-programação-no-banco-triggers-e-functions)
7. [Views e view materializada](#7-views-e-view-materializada)
8. [População de dados](#8-população-de-dados)
9. [Cinco consultas analíticas](#9-cinco-consultas-analíticas)
10. [Desempenho: índices e EXPLAIN ANALYZE](#10-desempenho-índices-e-explain-analyze)
11. [Concorrência: duas sessões simultâneas](#11-concorrência-duas-sessões-simultâneas)
12. [Segurança: a role `app_reservas`](#12-segurança-a-role-app_reservas)
13. [Requisitos do enunciado e onde cada um está](#13-requisitos-do-enunciado-e-onde-cada-um-está)
14. [Decisões de projeto e limitações](#14-decisões-de-projeto-e-limitações)

---

## 1. Organização dos arquivos

```
.
├── README.md                    este relatório
├── reset.sh                     recria o banco `reservas` do zero e roda todos os sql/*.sql em ordem
├── app.py                       a aplicação (menu de 4 opções)
├── requirements.txt             dependência Python (psycopg)
├── sql/                         o banco, em camadas; o nome do arquivo define a ordem de execução
│   ├── 01-schematic.sql         extensão, ENUMs, tabelas, PK/FK/UNIQUE/CHECK e o EXCLUDE
│   ├── 02-triggers.sql          trigger de auditoria e trigger de regra de negócio
│   ├── 03-functions.sql         create_reservation, cancel_reservation, occupancy_rate
│   ├── 04-views.sql             v_daily_agenda, v_user_reservations, mv_monthly_occupancy
│   ├── 05-seed.sql              população: usuários, salas, recursos e ~12 mil reservas
│   ├── 06-indexes.sql           os 2 índices de desempenho
│   └── 07-security.sql          role app_reservas e GRANT/REVOKE
├── analysis/                    scripts que geram as evidências
│   ├── queries.sql              as 5 consultas analíticas
│   ├── performance.sql          EXPLAIN ANALYZE antes e depois dos índices
│   ├── concurrency.sh           orquestra o teste de 2 sessões simultâneas
│   └── concurrency_session.sh   o que roda dentro de cada janela do teste
└── docs/                        evidências geradas (saídas e capturas de tela)
    ├── queries-output.txt       saída das 5 consultas
    ├── performance.txt          planos de execução antes e depois
    ├── concurrency.md           relatório detalhado da demonstração de concorrência
    └── concurrency/             log bruto e capturas de tela dos 3 cenários
```

Cada arquivo de `sql/` faz uma coisa só e depende dos anteriores, por isso a numeração: as
tabelas precisam existir antes dos triggers, as functions antes da view materializada (que chama
`occupancy_rate`), e a segurança por último, quando todos os objetos que ela protege já existem.

## 2. Como executar

**Pré-requisitos:** PostgreSQL 14 ou superior com os módulos contrib (traz o `btree_gist`),
Python 3.10+, e um usuário do sistema com permissão para criar bancos (por exemplo
`sudo -u postgres createuser -s $USER`).

```bash
# 1. Recria o banco inteiro (schema, triggers, functions, views, seed, índices, segurança)
./reset.sh

# 2. Ambiente Python
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# 3. Roda a aplicação
python3 app.py
```

O `reset.sh` apaga e recria o banco `reservas` a cada execução, então é seguro repeti-lo. Ele
usa `ON_ERROR_STOP`, ou seja, para no primeiro erro em vez de seguir com um banco pela metade.
Como o seed usa `random()`, os números exatos mudam a cada reset, mas as regras e a estrutura
são sempre as mesmas.

**Conexão da aplicação.** O app se conecta como a role `app_reservas`
(`localhost`, banco `reservas`, senha de desenvolvimento definida em `sql/07-security.sql`). Os
valores podem ser trocados por variáveis de ambiente: `PGHOST`, `PGDATABASE` e
`APP_RESERVAS_PASSWORD`. Para abrir um `psql` com essa mesma role:

```bash
psql -h localhost -U app_reservas -d reservas
```

(O `-h localhost` é necessário: sem ele o `psql` tenta autenticação por socket local, que casa
com o nome do usuário do sistema e não com o da role.)

**Regenerar as evidências:**

```bash
psql -d reservas -f analysis/queries.sql     | tee docs/queries-output.txt
psql -d reservas -f analysis/performance.sql | tee docs/performance.txt
```

## 3. Como usar a aplicação

```
===== Room and Laboratory Reservation =====
1) View room schedule for a specific day
2) Create a reservation
3) Cancel a reservation
4) Monthly occupancy report
0) Quit
```

| Opção | O que pergunta | O que executa no banco |
|---|---|---|
| 1 | ID da sala (1 a 12) e dia (`AAAA-MM-DD`) | `SELECT ... FROM v_daily_agenda WHERE room_id = ... AND reservation_date = ...` |
| 2 | ID do usuário, ID da sala, início e fim (`AAAA-MM-DD HH:MM`) | `SELECT create_reservation(user, room, início, fim)` |
| 3 | ID da reserva e ID do usuário dono | `SELECT cancel_reservation(reserva, usuário)` |
| 4 | Mês (`AAAA-MM`) | `SELECT ... FROM mv_monthly_occupancy WHERE month = ...` |

As datas são interpretadas no fuso `America/Recife` (a conexão define `timezone` na abertura).
Salas de 1 a 12 e usuários de 1 a 50 existem no seed; as salas 4, 8 são laboratórios e a 12 é o
Auditório Central.

**Sessão real de exemplo** (o seed cria as reservas 12001 e 12003 na Sala 01 para dois dias
depois da data do reset; as datas abaixo são as do reset de 07/12/2026). A reserva criada recebe
o próximo ID da sequência. Tentativas que falham também consomem IDs, por isso aqui ela é a 12006:

```
Option: 1
Room ID (1 a 12): 1
Date (AAAA-MM-DD): 2026-12-09

reservation_id | room_name | starts_at        | ends_at          | user_name | user_registration | status
---------------+-----------+------------------+------------------+-----------+-------------------+-------
12001          | Sala 01   | 09/12/2026 09:00 | 09/12/2026 11:00 | Aluno 1   | 20260001          | ACTIVE
12003          | Sala 01   | 09/12/2026 14:00 | 09/12/2026 16:00 | Aluno 2   | 20260002          | ACTIVE
(2 rows)

Option: 2          <- sobrepõe a reserva das 09h na mesma sala
User ID: 10   Room ID: 1   Start: 2026-12-09 09:30   End: 2026-12-09 10:30
[Database Error] Time conflict: the room is already reserved during part of this period.

Option: 2          <- 3 horas de duração
User ID: 10   Room ID: 3   Start: 2026-12-12 09:00   End: 2026-12-12 12:00
[Database Error] Maximum duration of 2 hours exceeded for reservation period.

Option: 2          <- reserva válida
User ID: 10   Room ID: 3   Start: 2026-12-12 10:00   End: 2026-12-12 12:00
Reservation created with sucess. ID: 12006

Option: 3          <- usuário que não é o dono
Reservation ID: 12006   User ID: 11
[Database Error] Reservation not found, already cancelled/finished, or owned by another user.

Option: 3          <- dono correto
Reservation ID: 12006   User ID: 10
Reservation cancelled with sucess.

Option: 4
Month (AAAA-MM): 2026-03

room_name         | room_type  | total_reservations | occupancy_pct
------------------+------------+--------------------+--------------
Sala 11           | CLASSROOM  | 121                | 59.41
Auditorio Central | AUDITORIUM | 112                | 55.11
Sala 10           | CLASSROOM  | 113                | 52.42
...
(12 rows)
```

Repare que todas as linhas `[Database Error]` são texto escrito no próprio PostgreSQL com
`RAISE EXCEPTION`. O código Python só captura a exceção, desfaz a transação (`rollback`) e
imprime `e.diag.message_primary`. Nenhuma dessas regras existe em `app.py`.

O app não lista salas nem usuários porque a role `app_reservas` não tem acesso às tabelas
(seção 12); ele só enxerga as views e só chama as functions.

## 4. Modelagem (DER e 3FN)

### 4.1 DER conceitual

Quais entidades existem e como se relacionam, sem detalhe de colunas:

```mermaid
erDiagram
    USUARIO ||--o{ RESERVA : faz
    SALA    ||--o{ RESERVA : "é reservada em"
    RESERVA ||--|{ LOG_RESERVA : gera
    SALA    }o--o{ RECURSO : possui
```

- Um usuário faz várias reservas; cada reserva pertence a exatamente um usuário (1:N).
- Uma sala recebe várias reservas; cada reserva é de uma única sala (1:N).
- Uma reserva gera ao menos um registro de log (o da criação) e pode gerar vários (1:N).
- Sala e recurso se relacionam de forma N:N (uma sala tem vários recursos e um recurso existe em
  várias salas); o atributo **quantidade** pertence ao relacionamento, não a nenhuma das pontas.

> A versão desenhada à mão do DER conceitual fica em `docs/der-conceitual.png`.

### 4.2 DER lógico

Tabelas reais, tipos, chaves primárias (PK), estrangeiras (FK) e únicas (UK):

```mermaid
erDiagram
    app_user ||--o{ reservation : "user_id"
    room ||--o{ reservation : "room_id"
    reservation ||--|{ reservation_log : "reservation_id"
    room ||--o{ room_equipment : "room_id"
    equipment ||--o{ room_equipment : "equipment_id"

    app_user {
        serial id PK
        text name
        varchar registration UK
        varchar email UK
        user_type type
    }
    room {
        serial id PK
        text name UK
        room_type type
        int capacity
    }
    equipment {
        serial id PK
        text name UK
        text description
    }
    room_equipment {
        int room_id PK,FK
        int equipment_id PK,FK
        int quantity
    }
    reservation {
        serial id PK
        int user_id FK
        int room_id FK
        tstzrange period
        reservation_status status
        timestamptz created_at
    }
    reservation_log {
        serial id PK
        int reservation_id FK
        reservation_action action
        varchar changed_by
        timestamptz changed_at
        jsonb old_data
        jsonb new_data
    }
```

> A versão exportada do DBeaver (View Diagram) fica em `docs/der-logico.png`.

São 6 tabelas (o mínimo exigido é 5): `app_user` (o nome `user` é palavra reservada no
PostgreSQL), `room`, `equipment`, `room_equipment` (a tabela de ligação do N:N), `reservation` e
`reservation_log`.

### 4.3 Justificativa de 3FN

**1FN.** Toda coluna guarda um valor atômico e não há grupos repetidos. Os equipamentos de uma
sala não ficam em colunas como `equip1, equip2`: viraram linhas da tabela de ligação
`room_equipment`. O intervalo `period` (`TSTZRANGE`) é um único valor de um tipo próprio do
PostgreSQL, com início e fim tratados em conjunto; é isso que permite o `EXCLUDE` da seção 5.

**2FN.** Só `room_equipment` tem chave composta `(room_id, equipment_id)`, e o seu único atributo,
`quantity`, depende da chave inteira: é a quantidade *daquele* equipamento *naquela* sala, e não
de um dos dois isoladamente. As demais tabelas têm chave simples (`id`), então não existe
dependência parcial possível.

**3FN.** Nenhum atributo não-chave depende de outro atributo não-chave:

- `app_user`: `name`, `registration`, `email` e `type` dependem só de `id`. `registration` e
  `email` são chaves candidatas (`UNIQUE`), não dependências transitivas.
- `room`: `name`, `type` e `capacity` dependem só de `id`.
- `equipment`: `name` e `description` dependem só de `id`.
- `reservation`: guarda apenas `user_id`, `room_id`, `period`, `status` e `created_at`. O nome do
  usuário ou da sala **não** é copiado para cá (dependeria de `user_id`/`room_id`, o que seria uma
  dependência transitiva); as views fazem o `JOIN` quando precisam exibir.
- Dados derivados (taxa de ocupação, total de reservas por mês) não são colunas das tabelas-base.
  Eles são calculados por `occupancy_rate()` e guardados na view materializada
  `mv_monthly_occupancy`, que é um cache de leitura declarado como tal e recriável a qualquer
  momento com `REFRESH`.

**Exceção deliberada: `reservation_log`.** As colunas `old_data` e `new_data` (`JSONB`) copiam o
conteúdo da reserva. Isso é desnormalização intencional: uma auditoria precisa congelar o estado
*no momento* da alteração. Se o log apontasse para a linha atual, uma edição posterior
reescreveria o histórico e a auditoria deixaria de provar o que aconteceu. O log é um registro
histórico que só recebe inserções, não dado corrente do domínio, então a regra de não duplicar
informação não se aplica a ele.

## 5. Integridade declarativa

**Chaves estrangeiras e `ON DELETE`:**

| FK | Regra | Justificativa |
|---|---|---|
| `room_equipment.room_id → room` | `CASCADE` | A linha só descreve "a sala X tem o equipamento Y". Sem a sala ela não tem significado, então some junto. |
| `room_equipment.equipment_id → equipment` | `CASCADE` | Idem: sem o equipamento no catálogo a linha não faz sentido. |
| `reservation.user_id → app_user` | `RESTRICT` | Reserva é histórico. Apagar um usuário não pode apagar silenciosamente suas reservas nem deixá-las órfãs; o banco obriga a decidir antes. |
| `reservation.room_id → room` | `RESTRICT` | Mesmo raciocínio: a ocupação histórica de uma sala não pode desaparecer com a remoção dela. |
| `reservation_log.reservation_id → reservation` | `RESTRICT` | A auditoria não pode ser perdida. Como todo `INSERT` gera log, na prática uma reserva nunca é apagada: ela é **cancelada** (`status = 'CANCELLED'`), o que preserva o histórico. |

**Demais restrições e tipos:**

- **`PRIMARY KEY`** em todas as tabelas (`SERIAL` nas entidades; chave composta em
  `room_equipment`).
- **`UNIQUE`**: `app_user.registration` e `app_user.email` (identificam a pessoa), `room.name` e
  `equipment.name` (evitam cadastro duplicado).
- **`NOT NULL`** em todas as colunas obrigatórias, para que um dado ausente seja recusado pelo
  banco e não interpretado pela aplicação. Só `equipment.description`, `old_data` e `new_data`
  aceitam `NULL`.
- **`CHECK`**: `room.capacity > 0`, `room_equipment.quantity > 0` e `valid_period` (período não
  vazio e com os dois limites finitos). `CHECK` só enxerga a linha que está sendo gravada.
- **`ENUM`** (`user_type`, `room_type`, `reservation_status`, `reservation_action`): conjunto
  fechado de valores, validado pelo banco e mais legível que códigos numéricos.
- **`VARCHAR(n)`** onde o formato é conhecido (`registration` com 11, `email` com 255,
  `changed_by` com 63, o tamanho de um nome de role) e `TEXT` para nomes livres.

**Sem sobreposição, com `EXCLUDE USING gist` (obrigatório):**

```sql
CONSTRAINT no_overlap EXCLUDE USING GIST (room_id WITH =, period WITH &&)
  WHERE (status = 'ACTIVE')
```

Lê-se: "não podem existir duas linhas ativas com a mesma sala e períodos que se sobrepõem". O
`WITH =` compara a sala por igualdade (por isso a extensão `btree_gist`, que ensina o índice GiST
a tratar inteiros) e o `WITH &&` compara os períodos pelo operador de sobreposição de intervalos.
Os períodos são `[início, fim)`, fechados à esquerda e abertos à direita, então uma reserva que
termina às 11h e outra que começa às 11h **não** conflitam.

Por que `EXCLUDE` e não `CHECK` ou trigger: um `CHECK` só enxerga a própria linha, e a regra
compara linhas diferentes. Um trigger que fizesse `SELECT` antes do `INSERT` teria uma janela
entre verificar e gravar, em que duas transações simultâneas passariam juntas. O `EXCLUDE` é
verificado dentro do índice, de forma atômica, inclusive contra transações ainda não confirmadas
(demonstrado na seção 11). O `WHERE status = 'ACTIVE'` faz uma reserva cancelada liberar o
horário.

## 6. Programação no banco: triggers e functions

### 6.1 Triggers (`sql/02-triggers.sql`)

| Trigger | Quando | O que faz |
|---|---|---|
| `trg_audit_reservation` | `AFTER INSERT OR UPDATE` em `reservation` | Grava em `reservation_log` a ação (`INSERT`, `CANCEL` quando o status vai de `ACTIVE` para `CANCELLED`, ou `UPDATE`), quem fez (`session_user`), quando e o estado antes/depois em `JSONB`. |
| `trg_validate_reservation` | `BEFORE INSERT OR UPDATE` em `reservation` | Regras de negócio: duração máxima de **2 horas** e no máximo **2 reservas ativas futuras por usuário**. |

A auditoria é `AFTER` porque só deve registrar o que de fato foi aceito (depois de passar pelo
`EXCLUDE`). A validação é `BEFORE` porque precisa poder recusar a linha antes de ela ser gravada.
Por isso, uma reserva de 3 horas num horário ocupado falha com a mensagem de duração, e não a de
conflito: o trigger `BEFORE` roda antes da checagem do índice.

O limite por usuário usa `SELECT ... FOR NO KEY UPDATE` na linha do usuário antes de contar. Sem
isso, duas sessões do mesmo usuário contariam ao mesmo tempo, ambas veriam "1 reserva" e ambas
gravariam, passando do limite. Travar a linha do usuário faz a segunda sessão esperar a primeira
terminar (seção 11, cenário 3). O limite só vale para reservas futuras e ativas, e o histórico não
conta.

### 6.2 Functions (`sql/03-functions.sql`)

| Function | Retorno | O que faz |
|---|---|---|
| `create_reservation(user_id, room_id, início, fim)` | `INT` (id da reserva) | Valida nulos, início antes do fim e não estar no passado; insere; traduz `exclusion_violation` em *"Time conflict..."* e `foreign_key_violation` em *"Unknown user or room."*. |
| `cancel_reservation(reservation_id, user_id)` | `VOID` | Muda o status para `CANCELLED` só se a reserva existe, está ativa e pertence ao usuário informado. Caso contrário, `RAISE EXCEPTION`. |
| `occupancy_rate(room_id, mês)` | `NUMERIC` | Taxa de ocupação em %: horas reservadas no mês ÷ horas disponíveis × 100. |

Pontos que valem registro:

- **Transação.** Cada chamada de function roda dentro de uma única transação do banco. O bloco
  `EXCEPTION` do `create_reservation` cria um subponto de salvamento: se o `INSERT` falhar, nada
  fica gravado e o erro é traduzido para uma mensagem legível.
- **`SECURITY DEFINER` com `SET search_path = public, pg_catalog`.** As functions executam com os
  privilégios de quem as criou. É assim que a role `app_reservas` consegue gravar sem ter nenhum
  acesso às tabelas. O `search_path` fixo impede que alguém redirecione nomes de objetos para um
  schema próprio.
- **`occupancy_rate`.** Assume 12 horas disponíveis por dia (`c_hours_per_day`), considera reservas
  `ACTIVE` e `DONE`, e usa a interseção (`period * v_range`) para contar só as horas que caem
  dentro do mês, inclusive de uma reserva que atravesse a virada. É `STABLE`, pois não altera dados.
- **Mensagens de erro** são frases completas, em inglês, escritas com `RAISE EXCEPTION`:

| Situação | Mensagem |
|---|---|
| Horário sobreposto | `Time conflict: the room is already reserved during part of this period.` |
| Mais de 2 h | `Maximum duration of 2 hours exceeded for reservation period.` |
| Terceira reserva futura | `The limit of 2 reservations per user has already been reached.` |
| Início depois do fim | `Invalid period: the start must be before the end.` |
| Início no passado | `Cannot create reservations in the past.` |
| Usuário ou sala inexistente | `Unknown user or room.` |
| Cancelamento inválido | `Reservation not found, already cancelled/finished, or owned by another user.` |

## 7. Views e view materializada

(`sql/04-views.sql`)

| Objeto | Para que serve |
|---|---|
| `v_daily_agenda` | Reservas `ACTIVE` e `DONE` com nome da sala, do usuário e `reservation_date` já no fuso de Recife. Alimenta a opção 1 do app. |
| `v_user_reservations` | Histórico de reservas por usuário (todos os status), com a sala e os horários. |
| `mv_monthly_occupancy` (materializada) | Para cada par sala × mês: total de reservas e taxa de ocupação. Alimenta a opção 4 do app. |

A view materializada guarda o resultado calculado em disco, porque `occupancy_rate` percorre as
reservas de cada sala em cada mês e seria caro refazer a cada consulta. A contrapartida é que ela
**não se atualiza sozinha**: depois de mudar reservas, é preciso rodar
`REFRESH MATERIALIZED VIEW mv_monthly_occupancy;` (o seed faz isso no final). Os meses listados
são os que têm ao menos uma reserva ativa ou concluída.

## 8. População de dados

(`sql/05-seed.sql`, executado pelo `reset.sh`)

| Tabela | Linhas | Como é gerada |
|---|---|---|
| `app_user` | 50 | `generate_series(1, 50)`: usuários 1 a 40 são `STUDENT` ("Aluno N"), 41 a 50 são `TEACHER` ("Professor N"). |
| `room` | 12 | 9 salas de aula, 2 laboratórios (`Lab 04` e `Lab 08`) e o Auditório Central (capacidade 200). |
| `equipment` | 5 | Projector, Computers, Interactive whiteboard, Air conditioning, Sound system. |
| `room_equipment` | 30 | Combinações sala × equipamento com `(id_sala + id_equipamento)` par, quantidade `(sala mod 5) + 1`. |
| `reservation` | **12.003** | 12.000 históricas + 3 reservas futuras de demonstração. |
| `reservation_log` | 12.003 | Preenchida automaticamente pelo trigger de auditoria; a prova de que o trigger funciona é o log ter exatamente uma linha por reserva. |

As 12.000 reservas históricas vêm de uma grade determinística: 12 salas × 250 dias × 4 horários
fixos por dia (8h, 10h, 14h e 16h). Dentro de cada espaço da grade, `random()` sorteia o usuário,
a duração (1 ou 2 horas; a chance de 2 horas aumenta com o número da sala, para as salas ficarem
com ocupações diferentes) e o status (aproximadamente 90% `DONE` e 10% `CANCELLED`). A grade
garante que nenhuma reserva se sobreponha a outra, então o `EXCLUDE` aceita tudo; o aleatório
dá variedade aos dados. As 3 reservas futuras são criadas chamando `create_reservation`, para
passar pelas mesmas regras que uma reserva real.

## 9. Cinco consultas analíticas

(`analysis/queries.sql`; saída completa em `docs/queries-output.txt`)

**Q1. JOIN: equipamentos de cada sala.** Une `room`, `room_equipment` e `equipment` para
responder "o que existe em cada sala?". Resultado: 30 linhas, por exemplo:

```sql
SELECT rm.name AS room, rm.type AS room_type, e.name AS equipment, re.quantity
FROM room rm
JOIN room_equipment re ON re.room_id = rm.id
JOIN equipment e       ON e.id = re.equipment_id
ORDER BY rm.name, e.name;
```
```
       room        | room_type  |       equipment        | quantity
-------------------+------------+------------------------+----------
 Auditorio Central | AUDITORIUM | Air conditioning       |        3
 Auditorio Central | AUDITORIUM | Computers              |        3
 Lab 04            | LABORATORY | Air conditioning       |        5
 ...
(30 rows)
```

**Q2. GROUP BY + HAVING: salas com taxa de cancelamento acima de 10%.** O `HAVING` filtra depois
de agrupar (o `WHERE` filtra antes); o `FILTER` conta só as reservas canceladas dentro do grupo.

```sql
SELECT rm.name AS room,
       COUNT(*) AS total_reservations,
       COUNT(*) FILTER (WHERE r.status = 'CANCELLED') AS cancelled,
       ROUND(100.0 * COUNT(*) FILTER (WHERE r.status = 'CANCELLED') / COUNT(*), 2) AS cancellation_pct
FROM reservation r
JOIN room rm ON rm.id = r.room_id
GROUP BY rm.id, rm.name
HAVING 100.0 * COUNT(*) FILTER (WHERE r.status = 'CANCELLED') / COUNT(*) > 10
ORDER BY cancellation_pct DESC;
```
```
  room   | total_reservations | cancelled | cancellation_pct
---------+--------------------+-----------+------------------
 Lab 08  |               1000 |       114 |            11.40
 Sala 03 |               1001 |       111 |            11.09
 Sala 05 |               1000 |       105 |            10.50
 Sala 02 |               1001 |       105 |            10.49
 Sala 09 |               1004 |       102 |            10.16
(5 rows)
```

**Q3. Subconsulta correlacionada com `NOT EXISTS`: usuários sem reserva ativa futura.** Para cada
usuário, a subconsulta procura uma reserva ativa futura dele; o usuário só aparece se ela não
achar nenhuma. `NOT EXISTS` é preferível a `NOT IN` porque não se confunde com valores `NULL`.
Resultado: 15 usuários (limitado por `LIMIT 15`), começando por "Aluno 3", "Aluno 6", "Aluno 7"
(os usuários 1 e 2 têm as reservas demo).

```sql
SELECT u.id, u.name, u.type
FROM app_user u
WHERE NOT EXISTS (
  SELECT 1 FROM reservation r
  WHERE r.user_id = u.id AND r.status = 'ACTIVE' AND lower(r.period) > now()
)
ORDER BY u.id
LIMIT 15;
```

**Q4. CTE: salas com horas reservadas acima da média.** A CTE `hours_per_room` soma as horas de
cada sala uma única vez e é reaproveitada para calcular a média e para filtrar.

```sql
WITH hours_per_room AS (
  SELECT room_id,
         SUM(EXTRACT(EPOCH FROM (upper(period) - lower(period))) / 3600.0) AS total_hours
  FROM reservation
  WHERE status IN ('ACTIVE', 'DONE')
  GROUP BY room_id
)
SELECT rm.name AS room,
       ROUND(h.total_hours, 1) AS total_hours,
       ROUND(h.total_hours - (SELECT AVG(total_hours) FROM hours_per_room), 1) AS above_average
FROM hours_per_room h
JOIN room rm ON rm.id = h.room_id
WHERE h.total_hours > (SELECT AVG(total_hours) FROM hours_per_room)
ORDER BY h.total_hours DESC;
```
```
       room        | total_hours | above_average
-------------------+-------------+---------------
 Auditorio Central |      1652.0 |         272.3
 Sala 11           |      1583.0 |         203.3
 Sala 10           |      1568.0 |         188.3
 Sala 09           |      1503.0 |         123.3
 Sala 07           |      1414.0 |          34.3
 Lab 08            |      1411.0 |          31.3
(6 rows)
```

As salas de número mais alto lideram porque, no seed, a chance de uma reserva durar 2 horas
cresce com o número da sala.

**Q5. Window function: as 3 salas mais ocupadas de cada mês.** `RANK() OVER (PARTITION BY month
ORDER BY occupancy_pct DESC)` reinicia o ranking a cada mês. A subconsulta externa existe porque
o `WHERE` não enxerga o resultado de uma window function.

```sql
SELECT month, rank_in_month, room_name, occupancy_pct
FROM (
  SELECT month, room_name, occupancy_pct,
         RANK() OVER (PARTITION BY month ORDER BY occupancy_pct DESC) AS rank_in_month
  FROM mv_monthly_occupancy
) ranked
WHERE rank_in_month <= 3
ORDER BY month, rank_in_month;
```
```
   month    | rank_in_month |     room_name     | occupancy_pct
------------+---------------+-------------------+---------------
 2026-01-01 |             1 | Auditorio Central |         56.45
 2026-01-01 |             2 | Sala 11           |         55.11
 2026-01-01 |             3 | Sala 10           |         51.88
 2026-02-01 |             1 | Auditorio Central |         55.06
 ...
```

Em meses com empate, o `RANK` dá a mesma posição aos empatados e pula a seguinte. Isso aparece
em `2026-09` (três salas empatadas em 12,78%, todas na posição 2, e nenhuma na 3) e em `2026-12`
(só há as reservas de demonstração, então a maioria das salas empata em 0,00%). Por isso a saída
tem mais de 3 linhas nesses meses.

## 10. Desempenho: índices e EXPLAIN ANALYZE

(`sql/06-indexes.sql`, `analysis/performance.sql`; planos completos em `docs/performance.txt`)

Foram criados dois índices, cada um pensado para uma consulta específica das views:

```sql
CREATE INDEX idx_reservation_user_status ON reservation (user_id, status);
CREATE INDEX idx_reservation_room_day
  ON reservation (room_id, ((lower(period) AT TIME ZONE 'America/Recife')::date));
```

- **Consulta A**, histórico de um usuário: `SELECT * FROM v_user_reservations WHERE user_id = 7 AND
  status = 'DONE'`. O índice composto `(user_id, status)` atende os dois filtros de igualdade.
- **Consulta B**, agenda de uma sala em um dia: `SELECT * FROM v_daily_agenda WHERE room_id = 5 AND
  reservation_date = '2026-03-10'`. O dia da agenda não é uma coluna, e sim a expressão
  `(lower(period) AT TIME ZONE 'America/Recife')::date`, então o índice precisa ser sobre a
  **mesma expressão** (índice funcional). Um índice comum não seria usado, pois o planejador só
  usa um índice de expressão quando a consulta contém exatamente aquela expressão.

O `performance.sql` apaga os índices, mede, recria e mede de novo, sempre com
`EXPLAIN (ANALYZE, BUFFERS)` e `ANALYZE` antes, para as estatísticas estarem atualizadas.

| Consulta | | Sem índice | Com índice |
|---|---|---|---|
| **A** (usuário 7, `DONE`) | Plano | `Seq Scan` em `reservation` | `Bitmap Index Scan` + `Bitmap Heap Scan` |
| | Custo estimado | 299,61 | 131,85 |
| | Tempo de execução | 0,479 ms | 0,137 ms (≈ 3,5× mais rápido) |
| | Páginas lidas (buffers) | 115 | 103 |
| | Linhas descartadas pelo filtro | 11.802 | 0 |
| **B** (sala 5, 10/03/2026) | Plano | `Seq Scan` em `reservation` | `Index Scan using idx_reservation_room_day` |
| | Custo estimado | 418,82 | 16,85 |
| | Tempo de execução | 0,750 ms | 0,032 ms (≈ 23× mais rápido) |
| | Páginas lidas (buffers) | 115 | 8 |
| | Linhas descartadas pelo filtro | 12.000 | 1 |

**Análise.**

- Sem índices o PostgreSQL só pode ler a tabela inteira (113 páginas) e jogar fora quase tudo:
  na consulta B ele examina 12.000 linhas para devolver 3.
- Na **consulta B** o ganho é grande: o índice vai direto às 4 entradas da sala 5 naquele dia e a
  leitura cai de 115 para 8 páginas. O custo estimado cai 25 vezes e o tempo real, 23 vezes.
- Na **consulta A** o ganho é menor, e isso é esperado. O usuário 7 tem 201 reservas `DONE`, cerca
  de 1,7% da tabela, mas espalhadas por 99 das 113 páginas (as linhas foram inseridas por sala e
  data, não por usuário). O índice evita examinar as 12.000 linhas, mas o PostgreSQL ainda precisa
  visitar quase todas as páginas para buscar as 201, por isso usa um *bitmap scan* em vez de um
  *index scan* simples e a redução de páginas é pequena (115 para 103).
- Os tempos absolutos são minúsculos porque a tabela é pequena e está toda em cache; o que
  generaliza para tabelas maiores é a mudança de plano e a queda de páginas lidas e de custo. Com
  milhões de linhas, a diferença de tempo cresceria junto.
- O índice parcial do `EXCLUDE` (`no_overlap`) é um GiST sobre `(room_id, period)` só de reservas
  ativas e não atende nenhuma dessas consultas, por isso os índices acima são necessários.

## 11. Concorrência: duas sessões simultâneas

(Relatório completo, com roteiro, comandos e saídas: [`docs/concurrency.md`](docs/concurrency.md))

Foram executadas duas sessões `psql` reais ao mesmo tempo, mais uma terceira janela de
monitoramento que lê `pg_stat_activity` e `pg_locks`. A sessão A abre uma transação, cria uma
reserva e a mantém aberta por 6 segundos; 2 segundos depois, a sessão B tenta uma operação
conflitante. Em todos os cenários, B fica **bloqueada por ≈ 4 segundos** até A terminar.

| Cenário | A | B | O que B esperava | Resultado de B |
|---|---|---|---|---|
| 1. Mesma sala, horário sobreposto | `COMMIT` | outro usuário, mesma sala | `Lock` / `transactionid` (xid de A) | `Time conflict: ...` |
| 2. Mesma sala, horário sobreposto | `ROLLBACK` | outro usuário, mesma sala | `Lock` / `transactionid` (xid de A) | reserva criada com sucesso |
| 3. Limite por usuário | `COMMIT` (2ª reserva do usuário) | 3ª reserva do mesmo usuário, em outra sala | `Lock` na linha do usuário em `app_user` | `The limit of 2 reservations ...` |

**Cenário 1** (B bloqueada, e o resultado final com a agenda mostrando só a reserva de A):

![Cenário 1: B bloqueada](docs/concurrency/cenario1-1-bloqueio.png)
![Cenário 1: resultado final](docs/concurrency/cenario1-2-final.png)

**Cenário 2** (A desiste; B passa):

![Cenário 2: B bloqueada](docs/concurrency/cenario2-1-bloqueio.png)
![Cenário 2: resultado final](docs/concurrency/cenario2-2-final.png)

**Cenário 3** (limite por usuário):

![Cenário 3: B bloqueada](docs/concurrency/cenario3-1-bloqueio.png)
![Cenário 3: resultado final](docs/concurrency/cenario3-2-final.png)

**Conclusão.** Sem proteção do banco, as duas corridas seriam do tipo "verifica e depois grava":
no nível padrão `READ COMMITTED`, cada sessão não enxerga o `INSERT` ainda não confirmado da
outra, as duas passariam na verificação e gravariam dados inválidos. Duas defesas fecham isso:

- O **`EXCLUDE no_overlap`** faz a verificação *dentro do índice*, que enxerga entradas de
  transações ainda abertas. Se encontra uma, a segunda sessão espera o desfecho da primeira: com
  `COMMIT` falha com o erro de conflito (cenário 1), com `ROLLBACK` a entrada deixa de valer e a
  inserção prossegue (cenário 2).
- O **`FOR NO KEY UPDATE` na linha de `app_user`** cria um ponto de serialização por usuário: a
  contagem de reservas e o `INSERT` acontecem um de cada vez para o mesmo usuário (cenário 3),
  sem bloquear usuários diferentes.

Repare nos IDs: o 12028 (tentativa de B que falhou, cenário 1) e o 12029 (reserva de A desfeita,
cenário 2) "somem" da sequência. Um `ROLLBACK` ou uma inserção que falha consome o número, e o
`SERIAL` nunca o devolve. Isso é esperado e inofensivo.

## 12. Segurança: a role `app_reservas`

(`sql/07-security.sql`)

A aplicação se conecta como `app_reservas`, que só pode:

- `EXECUTE` em `create_reservation`, `cancel_reservation` e `occupancy_rate`;
- `SELECT` em `v_daily_agenda`, `v_user_reservations` e `mv_monthly_occupancy`.

Ela **não** tem acesso direto a nenhuma tabela, nem à de auditoria, nem permissão de criar
objetos. O arquivo também retira os privilégios que o PostgreSQL concede por padrão a todos
(`PUBLIC`): o `EXECUTE` em functions novas, o `CREATE` no schema `public` e qualquer acesso às
tabelas. As functions de trigger (`fn_audit_reservation`, `fn_validate_reservation`) também ficam
fechadas.

As views funcionam mesmo sem acesso às tabelas porque executam com os privilégios do dono. As
functions de escrita funcionam por serem `SECURITY DEFINER`. Resultado de um teste real, conectado
como `app_reservas`:

```
reservas=> SELECT * FROM reservation LIMIT 1;
ERROR:  permission denied for table reservation
reservas=> SELECT * FROM reservation_log LIMIT 1;
ERROR:  permission denied for table reservation_log
reservas=> CREATE TABLE hack (x int);
ERROR:  permission denied for schema public
reservas=> SELECT fn_audit_reservation();
ERROR:  permission denied for function fn_audit_reservation
reservas=> SELECT count(*) FROM v_daily_agenda;        -- permitido
 10856
reservas=> SELECT occupancy_rate(1, DATE '2026-03-01'); -- permitido
 36.56
```

A auditoria também registra quem agiu: o trigger usa `session_user`, então as linhas de
`reservation_log` geradas pelo app mostram `changed_by = app_reservas`, e não o dono das
functions.

```
 id   | reservation_id | action | changed_by
------+----------------+--------+--------------
12004 |          12006 | INSERT | app_reservas
12005 |          12006 | CANCEL | app_reservas
```

> A senha da role (`sql/07-security.sql`) é de desenvolvimento e está no repositório só para o
> projeto rodar de ponta a ponta. Em um sistema real ela viria de um cofre de segredos.

## 13. Requisitos do enunciado e onde cada um está

| Requisito | Atendido por | Onde |
|---|---|---|
| App fina, 4 funcionalidades, sem ORM | `app.py` (psycopg, SQL escrito à mão) | seção 3 |
| App não valida conflito, limite nem duração | Nenhuma regra em `app.py`; as mensagens vêm do banco | seções 3 e 6 |
| ≥ 5 tabelas | 6 tabelas | seção 4.2 |
| DER conceitual e lógico + 3FN | Diagramas e justificativa | seção 4 |
| PK, FK com `ON DELETE` justificado, UNIQUE, NOT NULL, CHECK, ENUM | `sql/01-schematic.sql` | seção 5 |
| `EXCLUDE USING gist` com `tstzrange` | `no_overlap` | seção 5 |
| 2 triggers (auditoria + regra de negócio) | `trg_audit_reservation`, `trg_validate_reservation` | seção 6.1 |
| `criar_reserva` e `taxa_ocupacao` | `create_reservation`, `occupancy_rate` (+ `cancel_reservation`) | seção 6.2 |
| `RAISE EXCEPTION` com mensagens claras | Tabela de mensagens | seção 6.2 |
| 2 views + 1 materializada | `v_daily_agenda`, `v_user_reservations`, `mv_monthly_occupancy` | seção 7 |
| 5 consultas (JOIN, GROUP BY/HAVING, subconsulta, CTE, window) | `analysis/queries.sql` | seção 9 |
| ≥ 10 mil reservas com `generate_series`/`random()` | 12.003 reservas | seção 8 |
| 2 índices com EXPLAIN ANALYZE antes/depois e análise | `sql/06-indexes.sql`, `docs/performance.txt` | seção 10 |
| Demonstração com 2 sessões simultâneas | `docs/concurrency.md` e capturas | seção 11 |
| Role `app_reservas`: só EXECUTE em functions e SELECT em views | `sql/07-security.sql` | seção 12 |
| Banco populado com salas, alunos e recursos | `sql/05-seed.sql` | seção 8 |

## 14. Decisões de projeto e limitações

- **Capacidade da sala.** A coluna `room.capacity` existe e é validada (`CHECK (capacity > 0)`),
  mas a reserva não registra o número de participantes. Por isso o banco hoje **não** impede
  reservar uma sala para mais pessoas do que cabem nela. Para validar isso seria preciso uma
  coluna de participantes em `reservation` e uma checagem no trigger `trg_validate_reservation`.
- **Fuso horário.** Os horários ficam em `TIMESTAMPTZ` (guardados em UTC) e são exibidos em
  `America/Recife`. A data da agenda e o mês do relatório usam esse mesmo fuso.
- **Horas disponíveis.** A taxa de ocupação assume 12 horas úteis por dia (constante dentro de
  `occupancy_rate`). Troque-a se a instituição funcionar em outro horário.
- **View materializada.** O relatório mensal reflete o momento do último `REFRESH`. Reservas
  criadas depois só aparecem após novo refresh; meses sem nenhuma reserva não aparecem.
- **Status `DONE`.** Nenhuma rotina converte reservas `ACTIVE` já passadas em `DONE`; o seed já as
  cria como `DONE`. Num sistema real isso seria feito por uma tarefa agendada.
- **Cancelar em vez de apagar.** Não existe `DELETE` de reservas: o histórico é preservado por
  `RESTRICT` e pelo log, e o cancelamento é uma mudança de status.
- **Limites escolhidos.** Duração máxima de 2 horas e no máximo 2 reservas ativas futuras por
  usuário; o enunciado sugere 3 como exemplo, mas deixa o valor livre.
