"""Identidad del usuario autenticado.

No se definen register/login/refresh/logout: esas operaciones pertenecen a
Supabase Auth. ``/auth/me`` solo refleja las claims ya verificadas del JWT.

``DELETE /auth/me`` elimina definitivamente la cuenta y todos sus datos.
El id proviene del JWT verificado; nunca del cuerpo de la petición.

``GET /auth/me/events`` abre una conexión SSE (Server-Sent Events) para que la
app móvil reciba el evento ``account_deleted`` en tiempo real cuando la cuenta
es eliminada desde el portal web. La conexión se mantiene abierta mientras la
app esté en primer plano; el backend la usa para notificar exactamente ese evento.
"""

import asyncio
import logging
from collections import defaultdict
from typing import Annotated

from fastapi import APIRouter, Depends, Response
from fastapi.responses import StreamingResponse
from starlette.concurrency import run_in_threadpool

from app.core.errors import ApiException
from app.core.security import AuthenticatedUser
from app.routes.dependencies import get_current_user, get_services
from app.schemas.account import Account, AccountResponse
from app.schemas.error import COMMON_ERRORS
from app.services.container import Services

logger = logging.getLogger("nerilum")

router = APIRouter(prefix="/auth", tags=["auth"])

# Registro en memoria de colas SSE activas por user_id.
# Cada app conectada tiene su propia asyncio.Queue en la lista.
_sse_queues: dict[str, list[asyncio.Queue[str | None]]] = defaultdict(list)


@router.get("/me", response_model=AccountResponse, responses=COMMON_ERRORS)
def me(
    user: Annotated[AuthenticatedUser, Depends(get_current_user)],
) -> AccountResponse:
    return AccountResponse(account=Account(id=user.id, email=user.email))


@router.get(
    "/me/events",
    summary="Stream SSE de eventos de cuenta",
    response_description="text/event-stream con eventos account_deleted y keepalive",
    responses={**COMMON_ERRORS, 200: {"content": {"text/event-stream": {}}}},
)
async def account_events(
    user: Annotated[AuthenticatedUser, Depends(get_current_user)],
) -> StreamingResponse:
    """Abre una conexión SSE para la app móvil.

    La app se suscribe al iniciar sesión. El backend envía:
    - ``keepalive`` cada 30 s para mantener la conexión viva a través de
      proxies y el sistema operativo móvil.
    - ``account_deleted`` cuando la cuenta es eliminada desde el portal web.
      La app cierra sesión localmente al recibirlo, sin necesidad de esperar
      a que el JWT expire.

    La conexión se cierra limpiamente cuando el cliente desconecta o cuando
    se envía el evento de eliminación.
    """
    account_id = str(user.id)
    queue: asyncio.Queue[str | None] = asyncio.Queue()
    _sse_queues[account_id].append(queue)
    logger.debug("account_events: cliente SSE conectado para %s", account_id)

    async def stream():
        try:
            while True:
                try:
                    # Espera con timeout para enviar keepalives periódicos.
                    message = await asyncio.wait_for(queue.get(), timeout=30)
                except asyncio.TimeoutError:
                    yield "event: keepalive\ndata: {}\n\n"
                    continue
                if message is None:
                    # Señal de cierre (sent por delete_me).
                    break
                yield message
        finally:
            # Limpia la cola del registro al desconectar, sea por cierre
            # normal, error de red o cancelación del cliente.
            queues = _sse_queues.get(account_id, [])
            if queue in queues:
                queues.remove(queue)
            if not queues:
                _sse_queues.pop(account_id, None)
            logger.debug(
                "account_events: cliente SSE desconectado para %s", account_id
            )

    return StreamingResponse(
        stream(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
        },
    )


def _notify_account_deleted(account_id: str) -> None:
    """Envía el evento ``account_deleted`` a todas las conexiones SSE activas
    del usuario y cierra las colas. Llamar antes de eliminar el usuario en
    Supabase para que el token aún sea válido cuando la app lo reciba.
    """
    queues = _sse_queues.pop(account_id, [])
    for q in queues:
        q.put_nowait("event: account_deleted\ndata: {}\n\n")
        q.put_nowait(None)  # Señal de cierre del generador.
    if queues:
        logger.info(
            "account_events: evento account_deleted enviado a %d cliente(s) de %s",
            len(queues),
            account_id,
        )


@router.delete("/me", status_code=204, responses=COMMON_ERRORS)
async def delete_me(
    user: Annotated[AuthenticatedUser, Depends(get_current_user)],
    services: Annotated[Services, Depends(get_services)],
) -> Response:
    """Elimina definitivamente la cuenta autenticada y todos sus datos.

    Orden seguro:
    1. Notifica a la app móvil vía SSE (antes de revocar el token, para que
       la app pueda cerrar sesión limpiamente).
    2. Borra las filas de analyses (sin FK a auth.users, el borrado es explícito).
    3. Limpia la carpeta de Storage del usuario (best-effort; los huérfanos
       los limpia el script de reconciliación).
    4. Elimina el usuario de Supabase Auth al final, que borra ``profiles``
       por FK cascade y revoca las sesiones.
    """
    account_id = str(user.id)
    if services.auth_admin is None:
        raise ApiException(
            503,
            "account_deletion_unavailable",
            "La eliminación de cuenta no está disponible: el backend no "
            "tiene configurada la clave de servicio.",
        )

    # Paso 1: notificar a la app móvil antes de revocar el token.
    _notify_account_deleted(account_id)

    deleted_rows = await run_in_threadpool(
        services.analyses.delete_by_account, account_id
    )
    logger.info(
        "delete_me: %s filas de análisis borradas para %s", deleted_rows, account_id
    )

    if services.image_storage is not None:
        try:
            await run_in_threadpool(
                services.image_storage.remove, f"{account_id}/"
            )
        except ApiException as exc:
            # Best-effort: un fallo de Storage no cancela la eliminación.
            logger.warning(
                "delete_me: no se pudo limpiar Storage de %s: %s",
                account_id,
                exc.detail,
            )

    await run_in_threadpool(services.auth_admin.delete_user, account_id)
    logger.info("delete_me: cuenta eliminada: %s", account_id)
    return Response(status_code=204)
