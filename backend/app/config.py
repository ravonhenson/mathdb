"""Settings, from the environment (prefix MATHDB_) or a .env file."""

from functools import lru_cache
from typing import Literal

import json

from pydantic import Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="MATHDB_", env_file=".env", extra="ignore")

    env: Literal["dev", "prod"] = "dev"
    # Keys the app sends in X-API-Key. Required in prod; in dev, none means no auth.
    api_keys: list[SecretStr] = Field(default_factory=list)

    recognizer: Literal["gemini", "texteller", "fake"] = "gemini"
    gemini_api_key: SecretStr = SecretStr("")
    # On Lambda, secrets come from Secrets Manager by ARN (ECS injected them as values).
    api_keys_secret: str = ""
    gemini_api_key_secret: str = ""
    # Chosen on 62 crops of a real textbook (tools/math_acceptance): the most faithful
    # model tried, about 2.6 s a read at low thinking (10 s at its default).
    gemini_model: str = "gemini-3.8-flash"
    # low/medium/high (3.8 flash refuses minimal); empty leaves the model's default.
    gemini_thinking: str = "low"
    # auto: CUDA if there is one, else CPU. mps works on Apple silicon but is less tested.
    device: Literal["auto", "cpu", "cuda", "mps"] = "auto"
    num_beams: int = Field(default=1, ge=1, le=8)
    # Images read at once, per process. The model is one copy in memory; more than one
    # reader at a time mostly fights over the same cores.
    # Gemini reads over the network, so many at once are fine; TexTeller wants 1.
    max_concurrent: int = Field(default=16, ge=1)

    max_upload_bytes: int = 4 * 1024 * 1024
    max_pixels: int = 4_000_000
    # A crop of one equation; anything this big is a page or a mistake.
    max_side: int = 4096


    @field_validator("gemini_api_key", mode="before")
    @classmethod
    def _first_key(cls, value):
        """Secrets Manager holds keys as a JSON list, like api_keys; use the first."""
        text = value.get_secret_value() if isinstance(value, SecretStr) else value
        if isinstance(text, str) and text.lstrip().startswith("["):
            keys = json.loads(text)
            return keys[0] if keys else ""
        return value


def _secret(arn: str) -> str:
    import boto3
    return boto3.client("secretsmanager").get_secret_value(SecretId=arn)["SecretString"]


@lru_cache
def get_settings() -> Settings:
    settings = Settings()
    updates = {}
    if settings.api_keys_secret and not settings.api_keys:
        updates["api_keys"] = [SecretStr(key) for key in json.loads(_secret(settings.api_keys_secret))]
    if settings.gemini_api_key_secret and not settings.gemini_api_key.get_secret_value():
        updates["gemini_api_key"] = SecretStr(Settings._first_key(_secret(settings.gemini_api_key_secret)))
    return settings.model_copy(update=updates) if updates else settings
