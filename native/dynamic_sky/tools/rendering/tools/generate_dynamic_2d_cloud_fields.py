"""Bake the original tileable linear RGB fields used by Dynamic 2D.

The art master holds two independently drawn billowy density fields (R/G)
and a ruffled overcast underside (B). Alpha adds a broad broken-bank field
derived from the same artwork for daylight projection. This offline bake
needs NumPy, SciPy, and Pillow.
"""

import argparse
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import fft
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.special import ndtri
from scipy.stats import beta


SIZE = 2048
FREQUENCY_EDGES = np.array([4, 8, 16, 32, 64, 128, 256, 512], dtype=np.float32)
POWER_FRACTIONS = {
    "R": (0.215, 0.413, 0.232, 0.091, 0.036, 0.011, 0.0012, 0.00015, 0.00017),
    "G": (0.211, 0.428, 0.265, 0.0735, 0.016, 0.0049, 0.0016, 0.00016, 0.00016),
    "B": (0.012, 0.122, 0.354, 0.315, 0.153, 0.0374, 0.0065, 0.0003, 0.00022),
}


def remove_border_discontinuity(field):
    """Subtract the smooth component of a periodic-plus-smooth decomposition."""
    boundary = np.zeros_like(field)
    boundary[0, :] = field[-1, :] - field[0, :]
    boundary[-1, :] = -boundary[0, :]
    boundary[:, 0] += field[:, -1] - field[:, 0]
    boundary[:, -1] += field[:, 0] - field[:, -1]

    y = fft.fftfreq(field.shape[0]).astype(np.float32)
    x = fft.rfftfreq(field.shape[1]).astype(np.float32)
    laplacian = 2.0 * (np.cos(2.0 * np.pi * y[:, None]) + np.cos(2.0 * np.pi * x)) - 4.0
    laplacian[0, 0] = 1.0
    smooth_spectrum = fft.rfft2(boundary) / laplacian
    smooth_spectrum[0, 0] = 0.0
    return field - fft.irfft2(smooth_spectrum, s=field.shape)


def rescale_periodic(field):
    points = np.indices((SIZE, SIZE), dtype=np.float32)
    points[0] *= field.shape[0] / SIZE
    points[1] *= field.shape[1] / SIZE
    return map_coordinates(field, points, order=3, mode="grid-wrap")


def balance_scales(field, channel):
    """Shape octave contrast smoothly while retaining the art's spatial phases."""
    size = field.shape[0]
    spectrum = fft.rfft2(field - field.mean())
    y = fft.fftfreq(size, d=1.0 / size).astype(np.float32)
    x = fft.rfftfreq(size, d=1.0 / size).astype(np.float32)
    radius = np.hypot(y[:, None], x)
    bands = np.searchsorted(FREQUENCY_EDGES, radius, side="right")
    edges = np.r_[1.0, FREQUENCY_EDGES, 1024.0]
    centers = np.sqrt(edges[:-1] * edges[1:])
    log_radius = np.log2(np.maximum(1.0, radius))
    target_power = np.array(POWER_FRACTIONS[channel])
    for _ in range(2):
        power = np.square(np.abs(spectrum))
        power[:, 1:-1] *= 2.0
        measured = np.bincount(bands.ravel(), weights=power.ravel())
        measured /= measured.sum()
        gains = np.sqrt(target_power / np.maximum(measured, 1e-8))
        gains = np.clip(gains, 0.35, 3.2)
        gain = np.interp(log_radius, np.log2(centers), np.log(gains))
        spectrum *= np.exp(gain).astype(np.float32)
    return fft.irfft2(spectrum, s=field.shape)


def match_density_range(channel, field):
    # A monotonic remap keeps the clouds' shapes while restoring the mask response.
    probabilities = np.r_[0.00001, np.linspace(0.001, 0.999, 513), 0.99999]
    knots = np.quantile(field, probabilities)
    if channel == "B":
        targets = 0.145 + 0.2315 * np.exp(0.398 * ndtri(probabilities))
    else:
        mean, deviation = {"R": (0.515, 0.125), "G": (0.513, 0.127)}[channel]
        concentration = mean * (1.0 - mean) / (deviation * deviation) - 1.0
        targets = beta.ppf(probabilities, mean * concentration, (1.0 - mean) * concentration)
    return np.rint(np.clip(np.interp(field, knots, targets), 0.0, 1.0) * 255.0).astype(np.uint8)


def bake_channel(channel, art):
    field = np.asarray(art, dtype=np.float32) / 255.0
    field = remove_border_discontinuity(field)
    field = rescale_periodic(field)
    field = balance_scales(field, channel)
    return match_density_range(channel, field)


def bake_broad_bank(red, green):
    """Reserve opaque alpha for custom RGB maps with no daylight bank field."""
    rotated_green = np.roll(np.rot90(green), (311, 687), axis=(0, 1))
    red_mass = gaussian_filter(red.astype(np.float32), sigma=31, mode="wrap")
    green_mass = gaussian_filter(rotated_green.astype(np.float32), sigma=49, mode="wrap")
    mass = (0.62 * red_mass + 0.38 * green_mass) / 255.0
    thickness = np.clip((mass - 0.28) / 0.50, 0.0, 1.0)
    thickness *= thickness * (3.0 - 2.0 * thickness)
    return np.rint(255.0 * (1.0 - 0.65 * thickness)).astype(np.uint8)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    rendering = Path(__file__).resolve().parents[5] / "addons/dynamic_sky/rendering"
    parser.add_argument("--art", type=Path, default=rendering / "tools/source_art/dynamic_2d_cloud_art.png")
    parser.add_argument("--out", type=Path, default=rendering / "cloud_modes/dynamic_2d_cloud_fields.png")
    args = parser.parse_args()
    with Image.open(args.art) as source:
        art = source.convert("RGB")
    channels = [bake_channel(name, plane) for name, plane in zip("RGB", art.split())]
    channels.append(bake_broad_bank(channels[0], channels[1]))
    Image.fromarray(np.stack(channels, axis=-1)).save(args.out)


if __name__ == "__main__":
    main()
