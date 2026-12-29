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

# The -dev packages need libglib2.0-dev-bin, which needs Debian's python3. That
# conflicts with the image's Python 3.14, so apt would remove 3.14. The package
# only holds glib's developer tools, so an empty one stands in for it.
STUB=$(mktemp -d)
mkdir "${STUB}/DEBIAN"
cat > "${STUB}/DEBIAN/control" <<CONTROL
Package: libglib2.0-dev-bin
Version: $(apt-cache policy libglib2.0-dev-bin | awk '/Candidate:/ {print $2}')
Architecture: $(dpkg --print-architecture)
Multi-Arch: allowed
Maintainer: Koordinates CI <noreply@koordinates.com>
Description: empty stand-in for glib's developer tools
CONTROL
dpkg-deb --build "${STUB}" /tmp/libglib2.0-dev-bin.deb

apt-get install -q -y --no-install-recommends \
    /tmp/libglib2.0-dev-bin.deb \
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
