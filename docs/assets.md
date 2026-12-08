# Bundled Assets

Two global textures, both equirectangular (longitude −180→180 left to right, latitude 90→−90 top to bottom), sampled directly in shaders by lat/lon.

| File | Size | Format | Contents |
|---|---|---|---|
| `Resources/land_sdf.png` | 4096 × 2048 | 8-bit greyscale PNG | Signed distance to the coastline |
| `Resources/night_lights.png` | 4096 × 2048 | 8-bit greyscale PNG | Night-time light intensity |

Load each from the folder given by `ResourceLocator` with `MTKTextureLoader` (`.SRGB: false`, `.generateMipmaps: false`) into `.r8Unorm` textures.

## Land distance field

**Source:** Natural Earth 1:50m land polygons, GeoJSON, release v5.1.2: `https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_50m_land.geojson` (1,636,166 bytes). Public domain.

**Encoding:** value 0.5 (byte 128) on the coastline, above 0.5 on land, below 0.5 at sea. Distance scale: ±0.5 corresponds to ±32 pixels, clamped:

```text
byte = clamp(128 + signedDistancePixels * 4, 0, 255)    // positive on land
```

**Build steps** (`AssetBuilder land`):

1. Parse the GeoJSON polygons and multipolygons.
2. Rasterize to a 4096 × 2048 binary mask with CoreGraphics (`CGContext`, even-odd fill, longitude → x, latitude → y as above), antialiasing off.
3. Compute the signed distance in pixels with a two-pass Euclidean distance transform (Felzenszwalb–Huttenlocher) for land and for sea, horizontally wrapping across ±180°.
4. Encode and write the PNG.

## Night lights

**Source:** NASA Earth Observatory "Earth at Night" Black Marble 2016 greyscale, 13500 × 6750 (3 km) GeoTIFF from Visible Earth image 144897: `https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144897/BlackMarble_2016_3km_gray_geo.tif` (6,834,518 bytes). Public domain.

**Build steps** (`AssetBuilder lights`):

1. Load the source with ImageIO and convert to greyscale.
2. Resample to 4096 × 2048 (bilinear).
3. Apply a Gaussian blur, σ = 1.5 pixels, wrapping horizontally.
4. Apply a curve `out = pow(in, 1.4)` so faint rural light falls away and cities remain.
5. Write the PNG.

## Fetching sources (D33)

`Tools/AssetBuilder/fetch-sources.sh` (POSIX `sh`, system `curl`, no admin) downloads both files into the git-ignored `Tools/AssetBuilder/input/` as `ne_50m_land.geojson` and `night_lights_source.tif`, verifies each with `shasum -a 256` against the values in the script, and stops on a mismatch. The agent runs it; the maintainer does not need to download anything.

## AssetBuilder

A Swift package at `Tools/AssetBuilder/` with one executable target and no external dependencies:

```bash
swift run --package-path Tools/AssetBuilder AssetBuilder land   <input.geojson> Resources/land_sdf.png
swift run --package-path Tools/AssetBuilder AssetBuilder lights <input image>   Resources/night_lights.png
```

The generated PNGs are committed. `Tools/AssetBuilder/input/` is git-ignored.

## As built (task 3.5, 2026-12-08)

- `land`: 1,421 polygons, 33.7% of pixels land (equirectangular stretches the poles). The signed distance subtracts half a pixel so the 0.5 crossing lies on the land/sea pixel boundary; rows are padded with 64 wrapped columns on each side, exact for every distance the encoding keeps (±32 px). 1.06 MB.
- `lights`: the source GeoTIFF is RGB despite its name; it is drawn into a greyscale context at full size, then resampled with an explicit bilinear filter (wrapping in longitude), blurred and curved as above. 0.34 MB.
- `AssetBuilderCoreTests` cover the distance transform against brute force, the zero crossing, wrapping across ±180°, the encoding, the blur (normalised, wrapping) and the resample.
- Spot check (land byte, lights byte): Bengaluru 239/196, Lisbon 137/122, Tokyo 135/208, Tromsø 126/12, Suva 132/3, mid-Pacific 0/0, Atlantic off Lisbon 14/0, Sahara 255/0. Previews of both images show correct continents, no seam at ±180° and lights over real cities. The in-scene check (coastlines for the test locations, no seam at Suva) is task 3.6.

## Before the assets exist

Milestones 1–2 do not need them. Until they exist, the renderer binds 1 × 1 placeholder textures (sea everywhere, no lights) created in code, so everything runs without the files.

## Visual check

Render the composite for Bengaluru, Lisbon and Suva and confirm that coastlines are in the right place (compare with any map), that there is no seam at ±180°, and that city lights sit over real cities.
