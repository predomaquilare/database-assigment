#!/usr/bin/env python3

import os
from datetime import date, datetime

import psycopg


def connect():
    return psycopg.connect(
        host=os.getenv("PGHOST", "localhost"),
        dbname=os.getenv("PGDATABASE", "reservas"),
        user="app_reservas",
        password=os.getenv("APP_RESERVAS_PASSWORD", "zeppeli"),
        options="-c timezone=America/Recife",  
    )


def fmt(value):
    if value is None:
        return ""
    if isinstance(value, datetime):  
        return value.strftime("%d/%m/%Y %H:%M")
    if isinstance(value, date):
        return value.strftime("%d/%m/%Y")
    return str(value)


def print_table(cols, rows):
    if not rows:
        print("\n(no results)")
        return
    table = [[fmt(v) for v in row] for row in rows]
    widths = [max(len(c), *(len(r[i]) for r in table)) for i, c in enumerate(cols)]
    print()
    print(" | ".join(c.ljust(w) for c, w in zip(cols, widths)))
    print("-+-".join("-" * w for w in widths))
    for r in table:
        print(" | ".join(v.ljust(w) for v, w in zip(r, widths)))
    print(f"({len(rows)} rows)")


def run(conn, sql, params):
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            cols = [c.name for c in cur.description] if cur.description else []
            rows = cur.fetchall() if cur.description else []
        conn.commit()
        return cols, rows
    except psycopg.Error as e:
        conn.rollback()  
        print(f"\n[Database Error] {e.diag.message_primary}")
        return None


def agenda(conn):
    room = input("Room ID (1 a 12): ")
    day = input("Date (AAAA-MM-DD): ")
    res = run(
        conn,
        """SELECT reservation_id, room_name, starts_at, ends_at,
                  user_name, user_registration, status
             FROM v_daily_agenda
            WHERE room_id = %s::int AND reservation_date = %s::date
            ORDER BY starts_at""",
        (room, day),
    )
    if res:
        print_table(*res)


def create(conn):
    user = input("User ID: ")
    room = input("Room ID: ")
    start = input("Start date (AAAA-MM-DD HH:MM): ")
    end = input("End date (AAAA-MM-DD HH:MM): ")
    res = run(
        conn,
        "SELECT create_reservation(%s::int, %s::int, %s::timestamptz, %s::timestamptz)",
        (user, room, start, end),
    )
    if res:
        print(f"\nReservation created with sucess. ID: {res[1][0][0]}")


def cancel(conn):
    rid = input("Reservation ID: ")
    user = input("ID of the user who owns the reservation: ")
    res = run(conn, "SELECT cancel_reservation(%s::int, %s::int)", (rid, user))
    if res:
        print("\nReservation cancelled with sucess.")


def report(conn):
    month = input("Month (AAAA-MM): ")
    res = run(
        conn,
        """SELECT room_name, room_type, total_reservations, occupancy_pct
             FROM mv_monthly_occupancy
            WHERE month = (%s || '-01')::date
            ORDER BY occupancy_pct DESC, room_name""",
        (month,),
    )
    if res:
        print_table(*res)


MENU = """
===== Room and Laboratory Reservation =====
1) View room schedule for a specific day
2) Create a reservation
3) Cancel a reservation
4) Monthly occupancy report
0) Quit
"""

ACTIONS = {"1": agenda, "2": create, "3": cancel, "4": report}

def main():
    try:
        conn = connect()
    except psycopg.Error as e:
        print(f"Unable to connect: {e}")
        return
    try:
        while True:
            print(MENU)
            choice = input("Option: ").strip()
            if choice == "0":
                break
            action = ACTIONS.get(choice)
            if action:
                action(conn)
            else:
                print("Invalid option")
    except (KeyboardInterrupt, EOFError):
        print()
    finally:
        conn.close()


if __name__ == "__main__":
    main()
