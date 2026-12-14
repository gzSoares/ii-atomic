#!/usr/bin/bash
# Compila o freerdp-ii (cliente SDL do FreeRDP + patches do Remote Desktop da shell)
# num estagio a parte do Containerfile: as ferramentas de compilacao nao vao
# para a imagem, so /out/usr/lib/freerdp-ii (com as proprias libs do FreeRDP,
# achadas por rpath). Mesmas opcoes do scripts/remote/build-freerdp.sh da shell.
# Versao fixa, a do Fedora 45: os patches sao desta versao. O do viewport foi
# portado do 3.33.1 (validado no Arch) para o 3.34.2, que juntou a conversao de
# coordenadas do mouse em screenToRdp. Para subir de versao, refazer os patches.
set -euxo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX=/usr/lib/freerdp-ii
VERSION=3.34.2
dnf5 -y install dnf5-plugins cmake ninja-build gcc gcc-c++ patch
dnf5 -y builddep freerdp
dnf5 -y install SDL3-devel SDL3_ttf-devel SDL3_image-devel ffmpeg-devel
cd /tmp
curl -fsSL --retry 3 -o src.tar.gz "https://github.com/FreeRDP/FreeRDP/archive/refs/tags/${VERSION}.tar.gz"
tar xf src.tar.gz
SRC="/tmp/FreeRDP-${VERSION}"
for p in "$HERE"/patches/*.patch; do patch -d "$SRC" -p1 < "$p"; done
cmake -S "$SRC" -B "$SRC/build-ii" -GNinja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_RPATH="$PREFIX/lib64;$PREFIX/lib" \
    -DWITH_CLIENT_SDL=ON -DWITH_CLIENT_SDL2=OFF -DWITH_CLIENT_SDL3=ON \
    -DWITH_X11=OFF -DWITH_WAYLAND=OFF -DWITH_SERVER=OFF -DWITH_SAMPLE=OFF -DWITH_SHADOW=OFF \
    -DWITH_PROXY=OFF -DWITH_MANPAGES=OFF -DWITH_FUSE=ON -DWITH_PULSE=ON -DWITH_FFMPEG=ON \
    -DWITH_DSP_FFMPEG=ON -DWITH_SWSCALE=ON -DWITH_CUPS=OFF -DWITH_PCSC=OFF -DCHANNEL_URBDRC=OFF \
    -DWITH_WEBVIEW=OFF -DBUILD_TESTING=OFF -DWITH_VERBOSE_WINPR_ASSERT=OFF -DWITH_JPEG=ON \
    -DWITH_VAAPI=ON -DWITH_ICU=ON
ninja -C "$SRC/build-ii"
DESTDIR=/out cmake --install "$SRC/build-ii" > /dev/null
# so o necessario para rodar: binario do cliente e bibliotecas
rm -rf /out$PREFIX/include /out$PREFIX/share/man /out$PREFIX/lib*/pkgconfig /out$PREFIX/lib*/cmake
find /out$PREFIX/lib* -name '*.a' -delete
LD_LIBRARY_PATH="/out$PREFIX/lib64:/out$PREFIX/lib" "/out$PREFIX/bin/sdl-freerdp" /version
echo "$VERSION" > "/out$PREFIX/VERSION"
