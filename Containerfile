# ii-atomic: o sistema do notebook (Hyprland + shell illogical-impulse) como imagem bootc.
#
# Base: Universal Blue base-main (Fedora Atomic sem desktop, com codecs do negativo17).
# Driver NVIDIA (MX450, modulo "open") e v4l2loopback vem pre-compilados das
# imagens akmods da Universal Blue, o mesmo esquema que o Bluefin usa.
# A antiga base-nvidia parou no Fedora 44 (ultima imagem em 2026-11-07).
ARG FEDORA_VERSION=45
ARG BASE_IMAGE=ghcr.io/ublue-os/base-main
ARG AKMODS_FLAVOR=main

# Modulos de kernel pre-compilados (so os RPMs, nao entram na imagem final)
FROM ghcr.io/ublue-os/akmods:${AKMODS_FLAVOR}-${FEDORA_VERSION} AS akmods
FROM ghcr.io/ublue-os/akmods-nvidia-open:${AKMODS_FLAVOR}-${FEDORA_VERSION} AS akmods-nvidia

# freerdp-ii (cliente do Remote Desktop com os patches da shell): compilado
# sobre a mesma base, para as bibliotecas baterem; so /out vai para a imagem
FROM ${BASE_IMAGE}:${FEDORA_VERSION} AS freerdp
COPY build_files/freerdp /freerdp
RUN --mount=type=tmpfs,dst=/tmp /freerdp/build.sh

# Pasta de contexto montada so durante o build (nao entra na imagem)
FROM scratch AS ctx
COPY build_files /build_files
COPY packages /packages
COPY system_files /system_files
COPY --from=akmods /rpms /akmods
COPY --from=akmods-nvidia /rpms /akmods-nvidia
COPY --from=akmods-nvidia /kernel-rpms /kernel-rpms
COPY --from=freerdp /out /freerdp-out

FROM ${BASE_IMAGE}:${FEDORA_VERSION}

# GITHUB_TOKEN (optional): lets build.sh call the GitHub API without the
# anonymous rate limit; the workflow passes it, a local build works without it.
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=secret,id=GITHUB_TOKEN \
    --mount=type=cache,dst=/var/cache \
    --mount=type=tmpfs,dst=/tmp \
    /ctx/build_files/build.sh

# Confere se a imagem segue as regras do bootc
RUN bootc container lint
