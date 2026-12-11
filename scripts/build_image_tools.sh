#!/usr/bin/env bash
# Build the lossless JPEG and JPEG XL sidecars for the app's minimum OS.
set -euo pipefail
[[ "$(uname -sm)" == 'Darwin arm64' ]] || { echo 'JPEG sidecar build requires Apple Silicon macOS' >&2; exit 1; }
[[ $# == 0 ]] || { echo 'Usage: build_image_tools.sh' >&2; exit 2; }
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
git clone --depth 1 --branch 3.2.0 https://github.com/libjpeg-turbo/libjpeg-turbo.git "$work_dir/source"
cmake -S "$work_dir/source" -B "$work_dir/build" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_INSTALL_PREFIX="$work_dir/install" -DWITH_JPEG8=1 -DWITH_TURBOJPEG=0 \
  -DENABLE_SHARED=1 -DENABLE_STATIC=0 -DWITH_TESTS=0 -DWITH_TOOLS=1
cmake --build "$work_dir/build" --parallel "${CINEINSIGHT_BUILD_JOBS:-2}"
cmake --install "$work_dir/build"
python3 - "$repo_root" "$work_dir" <<'PY'
from pathlib import Path
import hashlib, json, shutil, subprocess, sys

repo, work = map(Path, sys.argv[1:])
jxl = work / 'libjxl'
docs = work / 'install/share/doc/libjxl'
docs.mkdir(parents=True)
sources = {source['component']: source for source in
           json.loads((repo / 'native/playback/runtime-sources.json').read_text())['sources']}
for component, directory, suffix, notices in (
    ('LIBJXL', jxl, '', ('LICENSE', 'AUTHORS', 'PATENTS')),
    ('BROTLI', jxl / 'third_party/brotli', '.brotli', ('LICENSE',)),
    ('JXL_HIGHWAY', jxl / 'third_party/highway', '.highway', ('LICENSE', 'LICENSE-BSD3')),
    ('JXL_LCMS', jxl / 'third_party/lcms', '.lcms', ('LICENSE', 'AUTHORS')),
):
    source = sources[component]
    archive = repo / 'build/native-playback/sources' / component / 'commit-source.tar.gz'
    if not archive.exists():
        archive = work / (component + '.tar.gz')
        subprocess.run(['curl', '-fLsS', '-o', str(archive), source['url']], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != source['sha256']:
        raise SystemExit(f'{component}: SHA-256 mismatch for {archive}')
    directory.mkdir(parents=True, exist_ok=True)
    subprocess.run(['tar', '-xf', str(archive), '-C', str(directory), '--strip-components=1'], check=True)
    for notice in notices:
        shutil.copyfile(directory / notice, docs / (notice + suffix))

# The pinned build must detect the LCMS tarball without a .git marker and
# leave Apple system libraries dynamic even with JPEGXL_STATIC enabled.
cmake = jxl / 'third_party/CMakeLists.txt'
cmake.write_text(cmake.read_text().replace('/lcms/.git"', '/lcms/include/lcms2.h"'))
cmake = jxl / 'CMakeLists.txt'
cmake.write_text(cmake.read_text().replace(
    'if (NOT MSVC)\n    string(APPEND CMAKE_EXE_LINKER_FLAGS " -static")',
    'if (NOT MSVC AND NOT APPLE)\n    string(APPEND CMAKE_EXE_LINKER_FLAGS " -static")',
))
PY
cmake -S "$work_dir/libjxl" -B "$work_dir/jxl-build" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
  -DJPEGXL_STATIC=ON -DJPEGXL_ENABLE_TOOLS=ON -DJPEGXL_ENABLE_TRANSCODE_JPEG=ON \
  -DJPEGXL_ENABLE_MANPAGES=OFF -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF \
  -DJPEGXL_ENABLE_DOXYGEN=OFF -DJPEGXL_ENABLE_FUZZERS=OFF -DJPEGXL_ENABLE_PLUGINS=OFF \
  -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_TCMALLOC=OFF -DJPEGXL_ENABLE_OPENEXR=OFF \
  -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_SKCMS=OFF -DJPEGXL_ENABLE_JPEGLI=OFF \
  -DCMAKE_DISABLE_FIND_PACKAGE_GIF=ON -DCMAKE_DISABLE_FIND_PACKAGE_PNG=ON \
  -DCMAKE_DISABLE_FIND_PACKAGE_JPEG=ON -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON
cmake --build "$work_dir/jxl-build" --target cjxl djxl --parallel "${CINEINSIGHT_BUILD_JOBS:-2}"
install -m 0755 "$work_dir/jxl-build/tools/cjxl" "$work_dir/jxl-build/tools/djxl" "$work_dir/install/bin/"

python3 -B - "$work_dir/install" "$repo_root" <<'PY'
from pathlib import Path
import shutil,sys,tempfile
source,repo=map(Path,sys.argv[1:])
sys.path.insert(0, str(repo / 'scripts'))
from bundle_image_tools import require_supported_macos, require_system_dependencies

for name in ('bin/jpegtran', 'lib/libjpeg.8.dylib', 'bin/cjxl', 'bin/djxl'):
    path = source / name
    if not path.is_file():
        raise SystemExit(f'Missing image tool build output: {name}')
    require_supported_macos(path)
for name in ('cjxl', 'djxl'):
    require_system_dependencies(source / 'bin' / name)

target=repo/'build/image-tools'; target.parent.mkdir(parents=True,exist_ok=True)
with tempfile.TemporaryDirectory(prefix='.image-tools-build-',dir=target.parent) as work:
    staged=Path(work)/'image-tools';shutil.copytree(source,staged,symlinks=True)
    if target.is_symlink(): raise SystemExit('Build output must not be a symlink')
    if target.exists(): shutil.rmtree(target)
    staged.rename(target)
print('Built macOS15 JPEG and JPEG XL tools:',target)
PY
