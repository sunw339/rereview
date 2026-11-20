class NotFound(Exception):
    pass


def create_note(conn, owner, title, body, tags=None):
    cur = conn.execute(
        "INSERT INTO notes (owner, title, body) VALUES (?, ?, ?)", (owner, title, body)
    )
    note_id = cur.lastrowid
    for tag in tags or []:
        conn.execute("INSERT INTO tags (note_id, tag) VALUES (?, ?)", (note_id, tag))
    conn.commit()
    return note_id


def get_note(conn, owner, note_id):
    row = conn.execute(
        "SELECT id, title, body FROM notes WHERE id = ? AND owner = ?", (note_id, owner)
    ).fetchone()
    if row is None:
        raise NotFound(note_id)
    return {"id": row[0], "title": row[1], "body": row[2]}


def list_notes(conn, owner):
    rows = conn.execute(
        "SELECT id, title FROM notes WHERE owner = ? ORDER BY id", (owner,)
    ).fetchall()
    return [{"id": r[0], "title": r[1]} for r in rows]
