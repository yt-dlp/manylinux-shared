#!/bin/bash

# Stop at any error, show all commands
set -exuo pipefail

# Get script directory
MY_DIR=$(dirname "${BASH_SOURCE[0]}")

# Get build utilities
# shellcheck source-path=SCRIPTDIR
source "${MY_DIR}/build_utils.sh"

# disable some pip warnings
export PIP_ROOT_USER_ACTION=ignore
export PIP_DISABLE_PIP_VERSION_CHECK=1
export PIP_NO_WARN_SCRIPT_LOCATION=0
# all cache goes to /tmp
export PIP_CACHE_DIR=/tmp/pip_cache/
export PIP_CERT=${SSL_CERT_FILE}

for PREFIX in /opt/shared-cpython*; do
	# Some python's install as bin/python3. Make them available as bin/python
	if [ -e "${PREFIX}/bin/python3" ] && [ ! -e "${PREFIX}/bin/python" ]; then
		ln -s python3 "${PREFIX}/bin/python"
	fi
	PY_VER=$("${PREFIX}/bin/python" -c "import sys; print('.'.join(str(v) for v in sys.version_info[:2]))")
	PY_GIL=$("${PREFIX}/bin/python" -c "import sysconfig; print('t' if sysconfig.get_config_vars().get('Py_GIL_DISABLED', 0) else '')")

	# Replace ensurepip-bundled pip wheel with manylinux-patched pip wheel
	ENSURE_PIP_DIR="${PREFIX}/lib/python${PY_VER}${PY_GIL}/ensurepip"
	rm -f "${ENSURE_PIP_DIR}/_bundled/"pip-*.whl
	PIP_WHEEL=$(find "/opt/_internal/pip-wheels/${PY_VER}" -name 'pip-*.whl')
	cp "${PIP_WHEEL}" "${ENSURE_PIP_DIR}/_bundled/"

	# Patch ensurepip so it will install the manylinux-patched pip version
	PIP_FNAME=$(basename "${PIP_WHEEL}")
	PIP_VERSION=${PIP_FNAME:4}  # strip "pip-"
	PIP_VERSION=${PIP_VERSION%%-py*}  # remove suffix starting at python tag, assumes it always start with -py
	sed -i "s/^_PIP_VERSION = .*/_PIP_VERSION = \"${PIP_VERSION}\"/g" "${ENSURE_PIP_DIR}/__init__.py"

	# Clean the site-packages if necessary
	if "${PREFIX}/bin/python" -m pip -V &>/dev/null; then
		"${PREFIX}/bin/python" -m pip uninstall -y -r <("${PREFIX}/bin/python" -m pip freeze --all)
	fi

	# Install the manylinux-patched pip for this python version.
	"${PREFIX}/bin/python" -m ensurepip --default-pip

	# Install pinned packages for this python version.
	"${PREFIX}/bin/python" -m pip install -U --require-hashes -r "${MY_DIR}/requirements/${PY_VER}/packages.txt"

	if [ -e "${PREFIX}/bin/pip3" ] && [ ! -e "${PREFIX}/bin/pip" ]; then
		ln -s pip3 "${PREFIX}/bin/pip"
	fi

	# Make versioned python commands available directly in environment.
	# Don't use symlinks: c.f. https://github.com/python/cpython/issues/106045
	cat <<EOF > "/usr/local/bin/py${PY_VER}${PY_GIL}"
#!/bin/sh
exec "${PREFIX}/bin/python" "\$@"
EOF
	chmod +x "/usr/local/bin/py${PY_VER}${PY_GIL}"
done

# remove cache
rm -rf /tmp/* || true
