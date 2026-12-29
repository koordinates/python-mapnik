#!/bin/bash
#
# Build the wheel in a kx-base-py314-build container.
#
# With TARGET_ARCH=arm64, cross-compile it in an amd64 container.
#
set -eu

export DEBIAN_FRONTEND=noninteractive

# kx-proposed carries PGDG builds of GDAL, PROJ and GEOS that are newer than ours
# but come without matching -dev packages. Build against the kx and Debian ones.
cat > /etc/apt/preferences.d/kx-proposed-last <<'PREF'
Package: *
Pin: release l=kx-proposed trixie
Pin-Priority: 100
PREF

if [ "${TARGET_ARCH-}" = arm64 ]; then
    dpkg --add-architecture arm64
    # The repo's amd64 and arm64 libc6 have different changelogs, and dpkg won't
    # install both unless it skips them.
    echo 'path-exclude=/usr/share/doc/*' > /etc/dpkg/dpkg.cfg.d/no-docs
fi
apt-get update -q

# Build an empty package, to stand in for one we can't install.
# Usage: stub_package <name> <version> <architecture> [extra control field]
stub_package() {
    local dir
    dir=$(mktemp -d)
    mkdir "${dir}/DEBIAN"
    {
        echo "Package: $1"
        echo "Version: $2"
        echo "Architecture: $3"
        echo "Maintainer: Koordinates CI <noreply@koordinates.com>"
        [ -z "${4-}" ] || echo "$4"
        echo "Description: empty stand-in package"
    } > "${dir}/DEBIAN/control"
    dpkg-deb --build "${dir}" "/tmp/$1.deb"
}

# The -dev packages need libglib2.0-dev-bin, which needs Debian's python3. That
# conflicts with the image's Python 3.14, so apt would remove 3.14. The package
# only holds glib's developer tools.
GLIB_VERSION=$(apt-cache policy libglib2.0-dev-bin | awk '/Candidate:/ {print $2}')
stub_package libglib2.0-dev-bin "${GLIB_VERSION}" "$(dpkg --print-architecture)" "Multi-Arch: foreign"

# libcairo2-dev is always native: pip builds pycairo with it, and setup.py
# imports pycairo to find its headers.
PACKAGES=(/tmp/libglib2.0-dev-bin.deb libcairo2-dev)
BUILD_ENV=("NUM_JOBS=${KX_BUILD_JOBS:-8}")

if [ "${TARGET_ARCH-}" = arm64 ]; then
    TRIPLET=aarch64-linux-gnu
    # libgdal-dev needs libexprtk-dev, which apt won't accept from another
    # architecture. We don't use it.
    stub_package libexprtk-dev-cross-stub 1 arm64 "Provides: libexprtk-dev"
    PACKAGES+=(
        /tmp/libexprtk-dev-cross-stub.deb
        crossbuild-essential-arm64
        libmapnik4.4:arm64
        libmapnik-dev:arm64
        libcairo2-dev:arm64
    )
else
    PACKAGES+=(libmapnik4.4 libmapnik-dev)
fi

apt-get install -q -y --no-install-recommends "${PACKAGES[@]}"

if [ "${TARGET_ARCH-}" = arm64 ]; then
    # Python's arm64 headers and build settings. Only unpacked, because the
    # packages can't be installed next to the amd64 ones.
    PYTHON_ARM64=$(mktemp -d)
    chmod 755 "${PYTHON_ARM64}"
    (
        cd "${PYTHON_ARM64}"
        apt-get download -q libpython-3.14-dev:arm64 libpython-3.14-minimal:arm64
        for deb in *.deb; do dpkg-deb -x "${deb}" .; done
        mkdir config
        cp "usr/lib/python3.14/_sysconfigdata__linux_${TRIPLET}.py" config/
    )
    # Make setuptools compile, link and name everything for arm64.
    BUILD_ENV+=(
        "PYTHONPATH=${PYTHON_ARM64}/config"
        "_PYTHON_HOST_PLATFORM=linux-aarch64"
        "_PYTHON_SYSCONFIGDATA_NAME=_sysconfigdata__linux_${TRIPLET}"
        "CC=${TRIPLET}-gcc"
        "CXX=${TRIPLET}-g++"
        "CPATH=${PYTHON_ARM64}/usr/include"
        "PKG_CONFIG_LIBDIR=/usr/lib/${TRIPLET}/pkgconfig:/usr/share/pkgconfig"
    )
fi

pip install --index-url https://pypi.org/simple/ build pycairo 'setuptools>=84.2.1' 'pybind11>=3.1.0'

export PYCAIRO=true
export SYSTEM_FONTS=/usr/share/fonts

# needs to be a X.Y.Z.P version for setuptools
COMMIT_TIME=$(git show -s --pretty=format:"%cd" --date=format:%Y%m%d%H%M%S)
perl -pi -e "s/version = \"(\d+\.\d+\.\d+).*\"/version = \"\$1.dev${COMMIT_TIME}\"/g" pyproject.toml

# build the wheel (to dist/)
env "${BUILD_ENV[@]}" python3 -m build -w --no-isolation .

if [ "${TARGET_ARCH-}" = arm64 ]; then
    ls dist/mapnik-*-linux_aarch64.whl
    CHECK=$(mktemp -d)
    python3 -m zipfile -e dist/mapnik-*.whl "${CHECK}"
    "${TRIPLET}-readelf" -h "${CHECK}/mapnik/_mapnik.cpython-314-${TRIPLET}.so" | grep AArch64
fi
