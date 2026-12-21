""" Tunnel records, kept in Firestore: one document per tunnel in the `tunnels` collection, named
    by its tunnel_id. Set FIRESTORE_EMULATOR_HOST to run against a local emulator instead.
"""
from typing import List

from fastapi import HTTPException, status
from google.cloud.firestore import Client
from pydantic import UUID4

from api.models import Tunnel
from common.util import project_id

_tunnels = Client(project=project_id()).collection("tunnels")


def get_tunnel(tunnel_id: UUID4) -> Tunnel:
    doc = _tunnels.document(str(tunnel_id)).get()
    if not doc.exists:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND)
    return Tunnel.model_validate(doc.to_dict())


def save_tunnel(t: Tunnel) -> None:
    # mode="json" turns UUIDs, IP addresses and datetimes into values Firestore can store
    _tunnels.document(str(t.tunnel_id)).set(t.model_dump(mode="json"))


def list_tunnels() -> List[Tunnel]:
    return [Tunnel.model_validate(d.to_dict()) for d in _tunnels.stream()]
