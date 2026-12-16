"""Petite API de notes : FastAPI + PostgreSQL."""

from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, HTTPException, Query, Response, status
from fastapi.responses import JSONResponse
from sqlalchemy import select, text
from sqlalchemy.orm import Session

from app.config import APP_VERSION, AUTO_CREATE_TABLES, INSTANCE_NAME
from app.database import get_session
from app.init_db import init_db
from app.models import Note
from app.schemas import NoteCreate, NoteRead


@asynccontextmanager
async def lifespan(_: FastAPI):
    if AUTO_CREATE_TABLES:
        init_db()
    yield


app = FastAPI(title="FastAPI Deploy Demo", version=APP_VERSION, lifespan=lifespan)


@app.middleware("http")
async def add_instance_header(request, call_next):
    # En-tête pratique pour voir quelle VM a répondu derrière le load balancer.
    response = await call_next(request)
    response.headers["X-Instance"] = INSTANCE_NAME
    return response


@app.get("/")
def root():
    return {
        "app": "fastapi-deploy-demo",
        "version": APP_VERSION,
        "instance": INSTANCE_NAME,
        "docs": "/docs",
    }


@app.get("/health")
def health(session: Session = Depends(get_session)):
    """Route de santé : utilisée par le load balancer et par deploy.yml."""
    try:
        session.execute(text("SELECT 1"))
    except Exception:  # noqa: BLE001 - toute erreur de base = service indisponible
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "error", "database": "unreachable", "instance": INSTANCE_NAME},
        )
    return {"status": "ok", "database": "ok", "instance": INSTANCE_NAME}


@app.get("/notes", response_model=list[NoteRead])
def list_notes(
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    session: Session = Depends(get_session),
):
    query = select(Note).order_by(Note.id).limit(limit).offset(offset)
    return session.scalars(query).all()


@app.post("/notes", response_model=NoteRead, status_code=status.HTTP_201_CREATED)
def create_note(payload: NoteCreate, session: Session = Depends(get_session)):
    note = Note(title=payload.title, content=payload.content)
    session.add(note)
    session.commit()
    session.refresh(note)
    return note


def _get_note_or_404(session: Session, note_id: int) -> Note:
    note = session.get(Note, note_id)
    if note is None:
        raise HTTPException(status_code=404, detail="Note introuvable")
    return note


@app.get("/notes/{note_id}", response_model=NoteRead)
def read_note(note_id: int, session: Session = Depends(get_session)):
    return _get_note_or_404(session, note_id)


@app.delete("/notes/{note_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_note(note_id: int, session: Session = Depends(get_session)):
    session.delete(_get_note_or_404(session, note_id))
    session.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
