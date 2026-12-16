# ii-atomic

O sistema do notebook (Hyprland + shell illogical-impulse) como imagem **bootc** sobre o Fedora Atomic.

- **Base:** `ghcr.io/ublue-os/base-main:45` (Universal Blue): Fedora Atomic sem desktop, com codecs do negativo17.
- **NVIDIA (MX450) e v4l2loopback:** módulos pré-compilados das imagens `akmods-nvidia-open` e `akmods` da Universal Blue, instalados pelo script da própria Universal Blue (o mesmo esquema do Bluefin). A antiga `base-nvidia` parou no Fedora 44 em 07/11/2026.
- **Imagem:** o GitHub Actions gera a imagem a cada push e todo dia, e publica em `ghcr.io/<seu-usuario>/ii-atomic`.
- **No PC:** atualizar é `sudo bootc upgrade` + reboot. Se algo quebrar, escolha a imagem anterior no boot ou rode `sudo bootc rollback`.

## O que tem aqui

| Caminho | Para que serve |
|---|---|
| `Containerfile` | Receita da imagem |
| `build_files/build.sh` | Instala repositórios, pacotes, arquivos de sistema e liga os serviços |
| `packages/shell.txt` | Hyprland + shell, com a lista do end4 para Fedora. **Se faltar algo, o build falha.** |
| `packages/extras.txt` | Equivalentes Fedora dos seus pacotes do Arch. Se faltar algo, o build só avisa. |
| `packages/copr.txt` | Repositórios COPR usados no build (desligados no sistema final) |
| `packages/remove.txt` | Pacotes retirados da base (`tuned-ppd`, que conflita com o power-profiles-daemon) |
| `system_files/` | Copiado para `/` da imagem: os seus ajustes do Arch, adaptados |
| `system_files/usr/share/ii-atomic/flatpaks.txt` | Flatpaks instalados sozinhos no boot (`ii-flatpak-install.service`) |
| `.github/workflows/build.yml` | Build + publicação no GHCR (assinatura cosign opcional) |
| `.github/workflows/build-iso.yml` | Gera um ISO instalador (manual) |
| `disk_config/iso.toml` | Configuração do instalador |
| `Justfile` | Build e testes locais |

### Ajustes de sistema trazidos do Arch

| No Arch | Na imagem |
|---|---|
| `/etc/modprobe.d/*` (áudio, blacklist do xe, NVIDIA RTD3, snd-aloop) | `/usr/lib/modprobe.d/` |
| `/etc/modules-load.d/*` (bbr, i2c-dev, v4l2loopback) | `/usr/lib/modules-load.d/` |
| `/etc/sysctl.d/99-*` (zram, bbr, nmi_watchdog) | `/usr/lib/sysctl.d/` |
| `/etc/udev/rules.d/*` (iGPU, Logitech HID++, NVIDIA PM) | `/usr/lib/udev/rules.d/` |
| `rapl-guard` (mantém o PL1 da CPU em 23 W; o firmware às vezes baixa para 6 W e prende a CPU em 400 MHz) | `/usr/libexec/rapl-guard` + `rapl-guard.service` |
| `rapl-fix-resume`, `igpu-resume` (reaplicam o PL1 e os ajustes da Iris Xe ao acordar) | `/usr/lib/systemd/system-sleep/` |
| `zram-generator.conf` (ram/2, zstd) | `/etc/systemd/` |
| `igpu-min-freq` (Iris Xe: mínimo 450 MHz e aceleração 60/40), `touchpad-rebind` | `/usr/lib/systemd/system/` + `/usr/libexec/touchpad-rebind` |
| `ii-login-theme` (visual da shell no login) | `/usr/libexec/ii-login-theme/apply` + units, apontando para `/var/home/geazi` |
| kernel `zswap.enabled=0` | `/usr/lib/bootc/kargs.d/10-ii.toml` |

No bootc, `/usr/local` aponta para `/var`, por isso tudo o que estava lá foi para `/usr/libexec`.

## Passo a passo

### 1. Subir no GitHub
```bash
cd ~/Projects/ii-atomic
git init -b main
git add .
git commit -m "ii-atomic: primeira versao"
gh repo create ii-atomic --public --source . --push
```
- O repositório pode ser privado. Nesse caso, o pacote no GHCR também fica privado e o PC precisa de login (`sudo podman login ghcr.io`) para baixar.

### 2. Esperar o build
Em **Actions > Build da imagem**, o primeiro build leva de 20 a 40 min. No log, procure:
- `Pacotes extras que nao existem no Fedora`: são os nomes para corrigir ou remover de `packages/extras.txt`;
- `Versoes chave`: a linha do `hyprland` (veja os riscos abaixo).

Depois, em **Packages** do perfil, deixe o pacote `ii-atomic` **público**. Assim o PC baixa sem login.

### 3. Testar antes de instalar (recomendado)
```bash
just build      # gera a imagem local
just versions   # hyprland, quickshell, qt, kernel
just vm         # disco qcow2 em ./output para abrir no app Machines
```

### 4. Instalar
**Opção A: ISO.** Rode **Actions > Gerar ISO**, baixe o artefato, grave no pendrive e instale com particionamento personalizado.

**Opção B: a partir de um Fedora Atomic já instalado** (Kinoite, Silverblue ou outra imagem Universal Blue):
```bash
sudo bootc switch ghcr.io/gzsoares/ii-atomic:latest
systemctl reboot
```

### 5. Trazer o /home
- Crie o usuário `geazi` com **UID 1000**, o mesmo do Arch, para as permissões baterem.
- Restaure o pc-backup ou o repo `ii-dotfiles`. No Fedora Atomic, a home fica em `/var/home/geazi` (`/home` é um link para lá).
- Quickshell/ii, configs do Hyprland, serviços de usuário, scrolloverview vem junto com o /home.
- Vêm na imagem: `czkawka_cli` (Duplicate Finder) em `/usr/bin`; o motor do Upscayl e os 7 modelos em `/usr/lib/upscayl` (sha256 conferidos no build); o freerdp-ii (FreeRDP 3.34.2 com os patches do Remote Desktop, compilado no estágio `freerdp` do Containerfile) em `/usr/lib/freerdp-ii`. A shell usa a cópia de `~/.local/opt` se existir, senão a da imagem. Também vem o Spicetify 2.46.7 (`/usr/lib/spicetify`, comando `spicetify`).
- O Spotify vem como Flatpak de **usuário** (serviço `ii-spotify-setup`, no primeiro login), não de sistema: só assim o Spicetify consegue alterar os arquivos dele. O `spicetify-reapply.path` da shell aplica o tema ii-shell quando o Spotify instala ou atualiza. O patch do viewport foi portado do 3.33.1 para o 3.34.2. O venv da busca de fotos (torch com CUDA, ~6,5 GB) não entra na imagem: o serviço de usuário `ii-imgsearch-setup` cria ele em `~/.local/share/imgsearch/venv` no primeiro login (Python 3.12 do Fedora) e tenta de novo a cada 10 min se faltar rede. O tema de ícones MacOS-Like (Files, Dolphin e GTK) também é montado na home, pelo serviço de usuário `ii-icons-setup` no primeiro login (instalador do Scrimas/MacOS-Like com `python3-pillow` e `librsvg2-tools` da imagem), porque o `recolor_folders.py` do matugen pinta as pastas no próprio tema a cada troca de wallpaper.

## Depois de instalado: o que muda no dia a dia

- **Sem `pacman`/`dnf install` no sistema.** Para um pacote novo, adicione-o em `packages/extras.txt` e faça push; a imagem nova chega no próximo `bootc upgrade`.
  - Ferramentas de usuário: Flatpak, `distrobox` (dá para ter um Arch dentro, com AUR), `pipx` e `uv`.
  - Emergência: `sudo bootc usr-overlay` deixa o `/usr` gravável até o reboot.
- **Atualizar:** `sudo bootc upgrade && systemctl reboot`. Ver o que está rodando: `bootc status`.
- **Scripts da shell que precisam de adaptação** (usam pacman/paru):
  - `sysupdate.sh` (Settings > About > Updates): trocar por `bootc upgrade --check` / `bootc upgrade` + `flatpak update`;
  - vigia de atualizações (`ii-update-watch`): a recompilação do Quickshell após Qt novo deixa de existir, porque o RPM vem pronto na imagem;
  - `ii-daily` / `pc-backup`: tirar `paccache` e `pacman -Qe`; a lista de pacotes passa a ser este repositório.

## Riscos conhecidos

1. **Hyprland com config em Lua.** O Arch tem o 0.57.2. A imagem usa o COPR `sdegler/hyprland`, o mesmo do end4. Se o build mostrar uma versão mais antiga, sem Lua, o Hyprland não carrega a sua config. Nesse caso é preciso compilar o Hyprland dentro do `build.sh`.
2. **Versão do Fedora.** O Containerfile fixa `FEDORA_VERSION=45`. Quando sair o Fedora 46, troque esse número (base e akmods mudam juntos). Se a base trouxer um kernel diferente do usado nos módulos, o build troca o kernel pelo dos akmods sozinho.
3. **Sem RPM Fusion.** A base usa o negativo17, e misturar os dois quebra o driver NVIDIA. Pacotes que só existem no RPM Fusion ficam de fora ou vão por Flatpak.
4. **Tela de login.** Se o Fedora da época não tiver `plasma-login-manager`, o build usa o SDDM e o tema `ii-login-theme` não se aplica.
5. **Quickshell** vem do COPR `errornointernet/quickshell` (compilado contra o Qt do Fedora; o build falha se o Qt não bater). Do `end-4/ii-package-builds` só vem o `matugen`.

## Sem equivalente direto (ficaram de fora)

| Arch | Alternativa |
|---|---|
| `paru`, `yay` | Não fazem sentido aqui: use o distrobox com Arch |
| `droidcam` | Flatpak ou distrobox (o microfone já estava desligado) |
| `gamescope-session-steam-git` | Steam via Flatpak + `gamescope` (já na imagem) |
| `brave-origin-bin` | `com.brave.Browser` (Flatpak), se ainda usar |
| `spotify-launcher` | `com.spotify.Client` (Flatpak, já na lista) |
| `localsend-bin` | `org.localsend.localsend_app` (Flatpak, já na lista) |
| `qmltermwidget`, `python-curl_cffi`, `python-pyaxmlparser`, `python-pyclip` | `pip`/`uv` no venv da shell, ou adicionar ao build |
| `illogical-impulse-*` | Desmembrados em `packages/shell.txt` |
