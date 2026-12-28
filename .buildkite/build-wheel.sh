#!/bin/bash
set -eu
# kx-proposed carries PGDG builds of GDAL, PROJ and GEOS that are newer than ours
# but come without matching -dev packages. Build against the kx and Debian ones.
cat > /etc/apt/preferences.d/kx-proposed-last <<'PREF'
Package: *
Pin: release l=kx-proposed trixie
Pin-Priority: 100
PREF

apt-get update -q
apt-get install -q -y --no-install-recommends \
    libmapnik4.0 \
    libmapnik-dev \
    libcairo2-dev

pip install --index-url https://pypi.org/simple/ build pycairo 'setuptools>=80.9.0' 'pybind11>=3.0.2'

export PYCAIRO=true
export SYSTEM_FONTS=/usr/share/fonts

# needs to be a X.Y.Z.P version for setuptools
COMMIT_TIME=$(git show -s --pretty=format:"%cd" --date=format:%Y%m%d%H%M%S)
perl -pi -e "s/version = \"(\d+\.\d+\.\d+).*\"/version = \"\$1.dev${COMMIT_TIME}\"/g" pyproject.toml

# build the wheel (to dist/)
python3 -m build -w --no-isolation .
