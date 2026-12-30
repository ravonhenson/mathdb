"""Turns an upload into an RGB array the model can read, or says why it can't."""

import io

import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError

ALLOWED_FORMATS = {"PNG", "JPEG", "HEIF", "WEBP"}


class BadImage(ValueError):
    pass


def decode(data: bytes, *, max_pixels: int, max_side: int) -> np.ndarray:
    if not data:
        raise BadImage("The image is empty.")
    try:
        image = Image.open(io.BytesIO(data))
    except UnidentifiedImageError:
        raise BadImage("That isn't an image.") from None
    if image.format not in ALLOWED_FORMATS:
        raise BadImage(f"Send PNG or JPEG, not {image.format}.")
    # Size comes from the header: check it before decoding the pixels.
    width, height = image.size
    if width < 8 or height < 8:
        raise BadImage("The image is too small to read.")
    if max(width, height) > max_side or width * height > max_pixels:
        raise BadImage(f"The image is too big ({width}×{height}). Send a crop of the math.")
    try:
        image = ImageOps.exif_transpose(image)
        if image.mode in ("RGBA", "LA", "P"):
            # Transparent PDF crops: put them on white, not black.
            rgba = image.convert("RGBA")
            background = Image.new("RGBA", rgba.size, "white")
            image = Image.alpha_composite(background, rgba)
        return np.asarray(image.convert("RGB"))
    except (OSError, ValueError):
        raise BadImage("The image is damaged.") from None
