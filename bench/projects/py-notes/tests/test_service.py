import pytest

from notes.db import connect
from notes.service import NotFound, create_note, get_note, list_notes


@pytest.fixture
def conn():
    return connect()


def test_create_and_get(conn):
    note_id = create_note(conn, "kim", "t", "b", ["a"])
    assert get_note(conn, "kim", note_id)["title"] == "t"


def test_get_is_scoped_to_owner(conn):
    note_id = create_note(conn, "kim", "t", "b")
    with pytest.raises(NotFound):
        get_note(conn, "lee", note_id)


def test_list_notes(conn):
    create_note(conn, "kim", "a", "b")
    create_note(conn, "lee", "c", "d")
    assert [n["title"] for n in list_notes(conn, "kim")] == ["a"]
