#!/usr/bin/bash
# Monta a imagem ii-atomic. Roda dentro do Containerfile, como root.
set -euxo pipefail

CTX=/ctx
FEDORA=$(rpm -E %fedora)
dnf5 -y install dnf5-plugins

# Le uma lista de pacotes: ignora comentarios e linhas vazias
pkgs() { sed 's/#.*//' "$CTX/packages/$1" | tr -s ' \t' '\n' | sed '/^$/d'; }

# ---------------------------------------------------------------- repositorios
# Sem RPM Fusion: a base-main ja traz ffmpeg completo e drivers VA-API pelo
# negativo17, e misturar os dois repositorios quebra o driver NVIDIA.

for repo in $(pkgs copr.txt); do
    dnf5 -y copr enable "$repo"
done

# VSCodium
cat > /etc/yum.repos.d/vscodium.repo <<'EOF'
[vscodium]
name=VSCodium
baseurl=https://download.vscodium.com/rpms/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://gitlab.com/paulcarroty/vscodium-deb-rpm-repo/-/raw/master/pub.gpg
EOF

# Vivaldi e Google Chrome instalam em /opt, que no bootc aponta para /var.
# Durante o build, /opt vira pasta de verdade; no fim, o conteudo vai para
# /usr/lib/opt e o tmpfiles recria os links em /var/opt a cada boot.
cat > /etc/yum.repos.d/vivaldi.repo <<'EOF'
[vivaldi]
name=Vivaldi
baseurl=https://repo.vivaldi.com/stable/rpm/x86_64
enabled=1
gpgcheck=1
gpgkey=https://repo.vivaldi.com/stable/linux_signing_key.pub
EOF
cat > /etc/yum.repos.d/google-chrome.repo <<'EOF'
[google-chrome]
name=Google Chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF

# ---------------------------------------------------------------- kernel + NVIDIA + v4l2loopback
# Os modulos pre-compilados so servem para o kernel exato com que foram feitos.
source "$CTX/akmods-nvidia/kmods/nvidia-vars"     # define KERNEL_VERSION
BASE_KERNEL=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel-core | tail -1)
if [ "$BASE_KERNEL" != "$KERNEL_VERSION" ]; then
    echo "=== Kernel da base ($BASE_KERNEL) != kernel dos modulos ($KERNEL_VERSION): trocando"
    for p in kernel kernel-core kernel-modules kernel-modules-core kernel-modules-extra; do
        rpm --erase --nodeps "$p" || true
    done
    dnf5 -y install \
        "$CTX"/kernel-rpms/kernel-[0-9]*.rpm \
        "$CTX"/kernel-rpms/kernel-core-*.rpm \
        "$CTX"/kernel-rpms/kernel-modules-*.rpm
fi
dnf5 versionlock add kernel kernel-core kernel-modules kernel-modules-core kernel-modules-extra

# Camera virtual (OBS, DroidCam): programa + modulo pre-compilado
dnf5 -y install "$CTX"/akmods/common/v4l2loopback-*.rpm \
    "$CTX"/akmods/kmods/kmod-v4l2loopback-"$KERNEL_VERSION"-*.rpm

# Driver NVIDIA com o script da propria Universal Blue (o nvidia-install.sh
# vem dentro da imagem akmods-nvidia-open). MULTILIB=0: sem libs 32 bits;
# a Steam, se usar, vai por Flatpak.
mkdir -p /tmp/akmods-nvidia
cp -a "$CTX"/akmods-nvidia/. /tmp/akmods-nvidia/
IMAGE_NAME=base AKMODNV_PATH=/tmp/akmods-nvidia MULTILIB=0 \
    bash /tmp/akmods-nvidia/ublue-os/nvidia-install.sh
rm -f /usr/share/vulkan/icd.d/nouveau_icd.*.json
ln -sf libnvidia-ml.so.1 /usr/lib64/libnvidia-ml.so
cat > /usr/lib/bootc/kargs.d/00-nvidia.toml <<'EOF'
kargs = ["rd.driver.blacklist=nouveau", "modprobe.blacklist=nouveau", "nvidia-drm.modeset=1"]
EOF

# ---------------------------------------------------------------- remocoes
for p in $(pkgs remove.txt); do
    rpm -q "$p" >/dev/null 2>&1 && dnf5 -y remove "$p" || true
done

# /opt vira pasta de verdade durante o build (microtex, Vivaldi e Chrome
# instalam ali); no fim o conteudo vai para /usr/lib/opt
if [ -L /opt ]; then rm /opt; fi
mkdir -p /opt

# ---------------------------------------------------------------- shell (obrigatorio)
dnf5 -y install --setopt=install_weak_deps=False $(pkgs shell.txt)

# matugen (cores da shell): RPM que o end4 publica, so a versao deste Fedora.
# O Quickshell NAO vem dai: aqueles RPMs sao antigos e foram compilados contra
# outro Qt. Ele vem do COPR errornointernet/quickshell (shell.txt).
mkdir -p /tmp/ii-rpms
# With the workflow's token the API call is not subject to the anonymous rate
# limit (403 from shared runner IPs). xtrace off so the token is not logged.
GH_AUTH=()
{ set +x; } 2>/dev/null
[ -s /run/secrets/GITHUB_TOKEN ] && GH_AUTH=(-H "Authorization: Bearer $(cat /run/secrets/GITHUB_TOKEN)")
curl -fsSL --retry 3 --retry-all-errors "${GH_AUTH[@]}" https://api.github.com/repos/end-4/ii-package-builds/releases/tags/packages-fedora \
    | jq -r '.assets[].browser_download_url' \
    | grep -E "/matugen-[^/]*\.fc${FEDORA}\.x86_64\.rpm$" \
    | sort -V | tail -1 \
    | while read -r url; do curl -fsSL --retry 3 -o "/tmp/ii-rpms/$(basename "$url")" "$url"; done
set -x
unset GH_AUTH
dnf5 -y install --nogpgcheck /tmp/ii-rpms/matugen-*.rpm

# O Quickshell usa APIs internas do Qt: a versao precisa bater exatamente
QT_MM=$(rpm -q --qf '%{VERSION}' qt6-qtbase | cut -d. -f1,2)
if ! rpm -q --requires quickshell-git | grep -q "Qt_${QT_MM}_PRIVATE_API"; then
    echo "ERRO: quickshell-git nao foi compilado contra o Qt ${QT_MM}"
    rpm -q --requires quickshell-git | grep PRIVATE_API
    exit 1
fi
rpm -q quickshell-git matugen

# ---------------------------------------------------------------- extras (opcional)
dnf5 -y install --skip-unavailable $(pkgs extras.txt) 2>&1 | tee /tmp/extras.log
echo "=== Pacotes extras que nao existem no Fedora ${FEDORA}:"
for p in $(pkgs extras.txt); do rpm -q --whatprovides "$p" >/dev/null 2>&1 || echo "  - $p"; done

# Navegadores e editor (/opt contornado como explicado acima)
dnf5 -y install vivaldi-stable google-chrome-stable codium
mkdir -p /usr/lib/opt
for d in /opt/*; do
    [ -e "$d" ] || continue
    name=$(basename "$d")
    mv "$d" "/usr/lib/opt/$name"
    echo "L+ /var/opt/$name - - - - /usr/lib/opt/$name" >> /usr/lib/tmpfiles.d/ii-opt.conf
done
rmdir /opt && ln -s var/opt /opt

# ---------------------------------------------------------------- Duplicate Finder e busca de fotos
# czkawka_cli: binario oficial do release (o Duplicate Finder da shell usa ele)
CZKAWKA_VER=12.0.2
CZKAWKA_SHA=61e7e8ac3f42338957ddc0739df653b9df6ff2958cab3b4cce14663b39c40843
curl -fsSL --retry 3 -o /usr/bin/czkawka_cli \
    "https://github.com/qarmin/czkawka/releases/download/${CZKAWKA_VER}/linux_czkawka_cli_x86_64"
echo "${CZKAWKA_SHA}  /usr/bin/czkawka_cli" | sha256sum -c -
chmod 755 /usr/bin/czkawka_cli
# Upscaler: motor oficial do Upscayl (upscayl-bin) + os 7 modelos do app Upscayl
UPSCAYL_BIN_VER=20251207-174704
UPSCAYL_ZIP_SHA=a9fab3c770b62f2b7a35d8d6d61eb4e8b3aef79128b665c919d080b85a2292f2
UPSCAYL_MODELS_REV=a00d55fee90e0f9435d5eaa86e76700df8199af8
mkdir -p /usr/lib/upscayl/models
curl -fsSL --retry 3 -o /tmp/upscayl.zip \
    "https://github.com/upscayl/upscayl-ncnn/releases/download/${UPSCAYL_BIN_VER}/upscayl-bin-${UPSCAYL_BIN_VER}-linux.zip"
echo "${UPSCAYL_ZIP_SHA}  /tmp/upscayl.zip" | sha256sum -c -
python3 -m zipfile -e /tmp/upscayl.zip /tmp/upscayl
install -m 755 "/tmp/upscayl/upscayl-bin-${UPSCAYL_BIN_VER}-linux/upscayl-bin" /usr/lib/upscayl/upscayl-bin
install -m 644 "/tmp/upscayl/upscayl-bin-${UPSCAYL_BIN_VER}-linux/LICENSE" /usr/lib/upscayl/LICENSE
rm -rf /tmp/upscayl /tmp/upscayl.zip
while read -r sha name; do
    curl -fsSL --retry 3 -o "/usr/lib/upscayl/models/$name" \
        "https://raw.githubusercontent.com/upscayl/upscayl/${UPSCAYL_MODELS_REV}/resources/models/$name"
    echo "$sha  /usr/lib/upscayl/models/$name" | sha256sum -c -
done < "$CTX/build_files/upscayl-models.sha256"

# Spicetify (tema ii-shell no Spotify): binario oficial + Themes/Extensions/jsHelper
SPICETIFY_VER=2.46.7
SPICETIFY_SHA=be73b8c82c445f0d5425ef6044d5d46330fb7a3413d81031225c71bba55bb3e2
curl -fsSL --retry 3 -o /tmp/spicetify.tgz \
    "https://github.com/spicetify/cli/releases/download/v${SPICETIFY_VER}/spicetify-${SPICETIFY_VER}-linux-amd64.tar.gz"
echo "${SPICETIFY_SHA}  /tmp/spicetify.tgz" | sha256sum -c -
mkdir -p /usr/lib/spicetify
tar xzf /tmp/spicetify.tgz -C /usr/lib/spicetify
rm -f /tmp/spicetify.tgz
ln -sf ../lib/spicetify/spicetify /usr/bin/spicetify

# Go Live (compartilhar tela): AppImage oficial extraido, para rodar sem FUSE
GOLIVE_VER=1.1.10
GOLIVE_SHA=096256784a37c25a96ac176f0d4e112c2a44a9a1dc62f753905a545982ea8dbb
curl -fsSL --retry 3 -o /tmp/Go-Live.AppImage \
    "https://github.com/Nem-Tudo/group-sharescreen/releases/download/v${GOLIVE_VER}/Go-Live-${GOLIVE_VER}.AppImage"
echo "${GOLIVE_SHA}  /tmp/Go-Live.AppImage" | sha256sum -c -
chmod +x /tmp/Go-Live.AppImage
(cd /tmp && ./Go-Live.AppImage --appimage-extract >/dev/null)
rm -rf /usr/lib/go-live
mv /tmp/squashfs-root /usr/lib/go-live
rm -f /tmp/Go-Live.AppImage
chmod -R a+rX /usr/lib/go-live
install -Dm644 /usr/lib/go-live/sharescreen.png /usr/share/icons/hicolor/512x512/apps/go-live.png
cat > /usr/share/applications/go-live.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Go Live
Comment=Go Live — compartilhe sua tela com quem estiver na mesma sala.
Exec=/usr/bin/go-live --no-sandbox %U
Icon=go-live
Terminal=false
StartupWMClass=sharescreen
MimeType=x-scheme-handler/golive;
Categories=Network;
DESKTOP
# o AppRun so acha a pasta sozinho dentro do AppImage: o lancador informa
cat > /usr/bin/go-live <<'LAUNCHER'
#!/usr/bin/bash
APPDIR=/usr/lib/go-live exec /usr/lib/go-live/AppRun "$@"
LAUNCHER
chmod 755 /usr/bin/go-live
if LD_LIBRARY_PATH=/usr/lib/go-live/usr/lib ldd /usr/lib/go-live/sharescreen | grep "not found"; then
    echo "ERRO: Go Live sem bibliotecas"
    exit 1
fi

# Remote Desktop: freerdp-ii (compilado no estagio "freerdp" do Containerfile);
# o pacote freerdp traz as bibliotecas de que ele precisa e o cliente do sistema
# como reserva
dnf5 -y install freerdp
cp -a "$CTX/freerdp-out/usr/lib/freerdp-ii" /usr/lib/
if ldd /usr/lib/freerdp-ii/bin/sdl-freerdp | grep "not found"; then
    echo "ERRO: freerdp-ii sem bibliotecas"
    exit 1
fi
/usr/lib/freerdp-ii/bin/sdl-freerdp /version

# Busca de fotos: o venv (torch CUDA, ~6,5 GB) e criado na home no primeiro
# login por ii-imgsearch-setup.service, com o Python 3.12 do Fedora
dnf5 -y install python3.12

# ---------------------------------------------------------------- arquivos de sistema
cp -a "$CTX/system_files/." /
# padroes do dconf (tema escuro, etc/dconf/db/distro.d/50-ii-theme)
dconf update
# o tema escuro precisa existir de verdade, senao os apps GTK3 caem no Adwaita claro
for t in /usr/share/themes/adw-gtk3-dark/gtk-3.0 /usr/lib64/qt6/plugins/platformthemes/KDEPlasmaPlatformTheme6.so; do
    [ -e "$t" ] || { echo "ERRO: tema ausente: $t"; exit 1; }
done

# ---------------------------------------------------------------- tela de login
if rpm -q plasma-login-manager >/dev/null 2>&1; then
    # O greeter importa modulos QML do plasma-workspace, mas o RPM do Fedora
    # nao o exige: sem eles a tela de login fica preta (visto em 2026-12-14).
    # Instala pelos caminhos dos modulos e falha o build se algum faltar.
    QML=/usr/lib64/qt6/qml
    GREETER_QML="org/kde/plasma/workspace/loginlockscreen
org/kde/plasma/workspace/keyboardlayout
org/kde/plasma/private/keyboardindicator
org/kde/breeze/components
org/kde/milou"
    dnf5 -y install plasma-workspace plasma-milou
    for m in $GREETER_QML; do
        [ -e "$QML/$m/qmldir" ] || dnf5 -y install "$QML/$m/qmldir" || true
    done
    for m in $GREETER_QML; do
        if [ ! -e "$QML/$m/qmldir" ]; then
            echo "ERRO: modulo QML do greeter ausente: $m (tela de login ficaria preta)"
            exit 1
        fi
    done
    systemctl enable plasmalogin.service
    systemctl enable ii-login-theme.path
else
    # Fedora sem Plasma Login Manager: usa SDDM (o tema da shell nao se aplica)
    dnf5 -y install sddm sddm-breeze
    systemctl enable sddm.service
fi

# ---------------------------------------------------------------- servicos
for unit in \
    bluetooth.service \
    NetworkManager.service \
    power-profiles-daemon.service \
    thermald.service \
    firewalld.service \
    sshd.service \
    podman.socket \
    waydroid-container.service \
    igpu-min-freq.service \
    rapl-guard.service \
    touchpad-rebind.service \
    ii-flatpak-install.service; do
    systemctl enable "$unit" || echo "AVISO: $unit nao existe na imagem"
done
systemctl --global enable ii-imgsearch-setup.service ii-spotify-setup.service

# Hyprland: a config Lua do shell precisa da versao nova
echo "=== Versoes chave:"
rpm -q hyprland quickshell-git qt6-qtbase kernel

# ---------------------------------------------------------------- limpeza
# Repositorios de terceiros ficam desligados no sistema instalado:
# atualizacao so pela imagem.
for repo in $(pkgs copr.txt); do dnf5 -y copr disable "$repo"; done
sed -i 's/^enabled=1/enabled=0/' /etc/yum.repos.d/{vscodium,vivaldi,google-chrome}.repo
# initramfs novo: inclui o driver NVIDIA (o nvidia-install.sh forca o
# carregamento cedo) e os ajustes de modprobe deste repositorio
KVER=$(ls /usr/lib/modules | head -1)
depmod -a "$KVER"
export DRACUT_NO_XATTR=1
dracut --no-hostonly --kver "$KVER" --reproducible --zstd -v --add ostree \
    -f "/usr/lib/modules/$KVER/initramfs.img"
chmod 0600 "/usr/lib/modules/$KVER/initramfs.img"

dnf5 clean all
rm -rf /tmp/* /var/log/dnf5* /var/lib/dnf
# bootc container lint: nada em /run e pastas de /var recriadas pelo tmpfiles
rm -rf /run/dnf /run/plasmalogin /run/selinux-policy
rm -f /var/lib/xkb/README.compiled
cat > /usr/lib/tmpfiles.d/ii-var.conf <<'EOF'
d /var/lib/lxc 0755 root root - -
d /var/lib/lxcfs 0755 root root - -
d /var/lib/power-profiles-daemon 0755 root root - -
d /var/lib/samba/drivers 0775 root printadmin - -
d /var/lib/waydroid 0755 root root - -
EOF
