def test_root(client):
    response = client.get("/")
    assert response.status_code == 200
    assert response.json()["docs"] == "/docs"
    assert "X-Instance" in response.headers


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"
    assert response.json()["database"] == "ok"


def test_create_and_read_note(client):
    created = client.post("/notes", json={"title": "Bonjour", "content": "Première note"})
    assert created.status_code == 201
    note = created.json()
    assert note["id"] > 0
    assert note["title"] == "Bonjour"

    fetched = client.get(f"/notes/{note['id']}")
    assert fetched.status_code == 200
    assert fetched.json()["content"] == "Première note"

    listing = client.get("/notes")
    assert [n["id"] for n in listing.json()] == [note["id"]]


def test_delete_note(client):
    note_id = client.post("/notes", json={"title": "À supprimer"}).json()["id"]
    assert client.delete(f"/notes/{note_id}").status_code == 204
    assert client.get(f"/notes/{note_id}").status_code == 404


def test_validation_error(client):
    assert client.post("/notes", json={"title": ""}).status_code == 422


def test_missing_note(client):
    assert client.get("/notes/999999").status_code == 404
