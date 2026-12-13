# Atalhos para testar no proprio PC antes de subir (precisa de podman e just).
image := "localhost/ii-atomic:latest"

# Gera a imagem localmente (com o token do `gh`, se logado, para a API do GitHub)
build:
    #!/usr/bin/env bash
    set -euo pipefail
    secret=()
    if tok=$(gh auth token 2>/dev/null) && [ -n "$tok" ]; then
        f=$(mktemp); trap 'rm -f "$f"' EXIT; printf '%s' "$tok" > "$f"
        secret=(--secret "id=GITHUB_TOKEN,src=$f")
    fi
    podman build --pull=newer "${secret[@]}" -t {{image}} .

# Abre um shell dentro da imagem gerada, para conferir pacotes
shell:
    podman run --rm -it {{image}} bash

# Mostra versoes do que importa
versions:
    podman run --rm {{image}} rpm -q hyprland quickshell-git matugen qt6-qtbase kernel

# Gera um disco qcow2 para testar em VM (saida em ./output)
vm:
    mkdir -p output
    sudo podman run --rm -it --privileged --pull=newer \
        --security-opt label=type:unconfined_t \
        -v ./output:/output \
        -v /var/lib/containers/storage:/var/lib/containers/storage \
        quay.io/centos-bootc/bootc-image-builder:latest \
        --type qcow2 --rootfs btrfs {{image}}
