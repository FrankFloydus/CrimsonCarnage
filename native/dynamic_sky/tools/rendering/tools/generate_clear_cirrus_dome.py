"""Bake original grayscale dome artwork into the Dynamic 2D linear opacity mask."""

import argparse
from pathlib import Path
from tempfile import NamedTemporaryFile

import numpy as np
from PIL import Image


RENDERING = Path(__file__).resolve().parents[5] / "addons/dynamic_sky/rendering"
DEFAULT_OUTPUT = RENDERING / "cloud_modes/clear_cirrus_dome.png"
DEFAULT_ART = RENDERING / "tools/source_art/clear_cirrus_dome_art.png"
SIZE = 2048
DOME_CENTER = np.array([0.500942, 0.500422], dtype=np.float32)
ART_ROLL_DEGREES = -11.0
ART_DIAMETER_SCALE = 0.99


def read_linear_mask(path: Path) -> np.ndarray:
    with Image.open(path) as image:
        if image.width != image.height:
            raise ValueError(f"Stereographic dome art must be square: {path}")
        gray = np.asarray(image.convert("L"), dtype=np.float32) / 255.0
    return np.where(gray < 0.04045, gray / 12.92, ((gray + 0.055) / 1.055) ** 2.4)


def sample_mask(mask: np.ndarray, uv: np.ndarray) -> np.ndarray:
    height, width = mask.shape
    u = np.clip(uv[..., 0] * width - 0.5, 0.0, width - 1)
    v = np.clip(uv[..., 1] * height - 0.5, 0.0, height - 1)
    x = np.floor(u).astype(np.int32)
    y = np.floor(v).astype(np.int32)
    next_x = np.minimum(x + 1, width - 1)
    next_y = np.minimum(y + 1, height - 1)
    weight_x, weight_y = u - x, v - y
    upper = (1.0 - weight_x) * mask[y, x] + weight_x * mask[y, next_x]
    lower = (1.0 - weight_x) * mask[next_y, x] + weight_x * mask[next_y, next_x]
    return upper * (1.0 - weight_y) + lower * weight_y


def bake(mask: np.ndarray) -> np.ndarray:
    position = (np.arange(SIZE, dtype=np.float32) + 0.5) / SIZE
    centered_uv = np.stack(np.meshgrid(position, position), axis=-1) - DOME_CENTER
    radius = np.hypot(centered_uv[..., 0], centered_uv[..., 1]) * 2.0
    angle = np.deg2rad(ART_ROLL_DEGREES)
    cosine, sine = np.cos(angle), np.sin(angle)
    rotation = np.array([[cosine, -sine], [sine, cosine]], dtype=np.float32)
    art_uv = (centered_uv @ rotation) * ART_DIAMETER_SCALE + 0.5
    opacity = sample_mask(mask, art_uv)

    # Keep a nearly clear zenith and thicker cirrus toward the horizon.
    radial_gain = np.interp(
        radius,
        [0.0, 0.25, 0.42, 0.55, 0.69, 0.78, 0.87, 0.96, 1.10],
        [0.15, 0.42, 1.13, 1.08, 1.24, 1.29, 1.29, 1.25, 1.12],
    )
    # Keep the broad veil faint while retaining bright, localized filaments.
    highlight = np.clip((opacity - 0.22) / 0.40, 0.0, 1.0)
    highlight = highlight * highlight * (3.0 - 2.0 * highlight)
    gain = radial_gain * (0.36 + 0.29 * highlight)
    calibrated = 1.0 - (1.0 - opacity) ** gain
    return np.uint8(np.round(np.clip(calibrated, 0.0, 1.0) * 255))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, nargs="?", default=DEFAULT_ART,
                        help="Original square dome artwork in sRGB grayscale.")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="Linear opacity PNG output.")
    options = parser.parse_args()
    image = Image.fromarray(bake(read_linear_mask(options.source)))
    options.output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(suffix=".tmp", dir=options.output.parent, delete=False) as pending:
        pending_path = Path(pending.name)
        image.save(pending, format="PNG", optimize=True)
    try:
        pending_path.replace(options.output)
    finally:
        pending_path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
