import hmac
from typing import Annotated

from fastapi import Depends, Header, HTTPException, status

from app.config import Settings, get_settings


def require_api_key(
    settings: Annotated[Settings, Depends(get_settings)],
    x_api_key: Annotated[str | None, Header()] = None,
) -> None:
    keys = settings.api_keys
    if not keys and settings.env == "dev":
        return
    if x_api_key is not None and any(
        hmac.compare_digest(x_api_key.encode(), key.get_secret_value().encode()) for key in keys
    ):
        return
    raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Missing or wrong API key.")
