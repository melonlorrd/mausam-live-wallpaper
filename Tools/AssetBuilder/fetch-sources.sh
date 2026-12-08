#!/bin/sh
# Downloads the two asset sources into Tools/AssetBuilder/input/ and checks their SHA-256 (D33,
# docs/assets.md). Needs only the system curl and shasum; never sudo.
set -eu
cd "$(dirname "$0")"
mkdir -p input

fetch() { # url name sha256
    if [ -f "input/$2" ] && [ "$(shasum -a 256 "input/$2" | cut -d' ' -f1)" = "$3" ]; then
        echo "input/$2 already present and verified"
        return
    fi
    echo "Downloading $2"
    curl -fL --retry 3 --max-time 600 -o "input/$2.partial" "$1"
    actual=$(shasum -a 256 "input/$2.partial" | cut -d' ' -f1)
    if [ "$actual" != "$3" ]; then
        rm -f "input/$2.partial"
        echo "Checksum mismatch for $2: expected $3, got $actual" >&2
        exit 1
    fi
    mv "input/$2.partial" "input/$2"
    echo "input/$2 verified"
}

# Natural Earth 1:50m land polygons, release v5.1.2 (public domain).
fetch "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_50m_land.geojson" \
    ne_50m_land.geojson e874b27a51d146452be360cafb3cc50c86001074a67d534113e6534682f9826b
# NASA Earth Observatory Black Marble 2016 greyscale, 13500 x 6750, Visible Earth 144897 (public domain).
fetch "https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144897/BlackMarble_2016_3km_gray_geo.tif" \
    night_lights_source.tif 3c1bc09978fa6a7f2c65453460fbd290b66441389f1135c111d699816b59b926
