# syntax=docker/dockerfile:1
# ---------------------------------------------------------
# snic/devenv — Full CLI + TUI development environment
#
# Multi-stage build:
#   Stage 1 (nix-builder): build the CLI toolset from the locked flake
#   Stage 2 (final): FROM snic/nvim + shell + TUI tools + configs
#
# Build:  docker build -f _images/devenv/Dockerfile -t snic/devenv .
# Run:    docker run -it --rm -v $(pwd):/home/developer/workspace snic/devenv
# ---------------------------------------------------------
# Pin parent image tag — override with --build-arg NVIM_TAG=<tag> for specific versions
ARG NVIM_TAG=latest

# ============================================================
# Stage 1: Build and stage the Nix runtime closure
# ============================================================
FROM nixos/nix:2.36.0 AS nix-builder

COPY nix/ /src/nix/

RUN mkdir /closure \
    && nix --extra-experimental-features 'nix-command flakes' build \
    --option sandbox false --no-update-lock-file --max-jobs auto \
    --out-link /closure/devenv path:/src/nix#devenv-env \
    && nix-store --query --requisites /closure/devenv > /closure/paths \
    && nix-collect-garbage

# ============================================================
# Stage 2: Final image — snic/nvim + shell + TUI tools
# ============================================================
FROM snic/nvim:${NVIM_TAG}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG IMAGE_VERSION=dev

LABEL org.opencontainers.image.source="https://github.com/snics/dotfiles" \
    org.opencontainers.image.title="snic/devenv" \
    org.opencontainers.image.description="Full CLI + TUI development environment" \
    org.opencontainers.image.version="${IMAGE_VERSION}"

USER root

# System setup: dpkg excludes + shell deps + locale + chsh (one layer)
# hadolint ignore=DL3008
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    echo 'path-exclude=/usr/share/doc/*' >> /etc/dpkg/dpkg.cfg.d/excludes \
    && echo 'path-exclude=/usr/share/man/*' >> /etc/dpkg/dpkg.cfg.d/excludes \
    && echo 'path-exclude=/usr/share/locale/*' >> /etc/dpkg/dpkg.cfg.d/excludes \
    && echo 'path-exclude=/usr/share/info/*' >> /etc/dpkg/dpkg.cfg.d/excludes \
    && apt-get update && apt-get install -y --no-install-recommends \
    zsh tmux jq less file locales procps knockd woff-tools \
    && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
    && locale-gen \
    && chsh -s /bin/zsh developer \
    && printf '\n%s\n' "fpath=(/opt/devenv/share/zsh/site-functions \$fpath)" >> /etc/zsh/zshenv

# Nix binaries and wrappers reference the absolute store paths. Bind mounts keep
# the builder's store out of the final layer while copying the needed paths.
RUN --mount=type=bind,from=nix-builder,source=/nix/store,target=/tmp/nix-store \
    --mount=type=bind,from=nix-builder,source=/closure,target=/tmp/closure \
    mkdir -p /nix/store /opt \
    && sed 's|^/nix/store/|/tmp/nix-store/|' /tmp/closure/paths \
    | xargs cp -a -t /nix/store \
    && cp -P /tmp/closure/devenv /opt/

# snic/nvim already includes /home/developer/.local/bin in PATH.
ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    LOCALE_ARCHIVE=/opt/devenv/lib/locale/locale-archive \
    SSL_CERT_FILE=/opt/devenv/etc/ssl/certs/ca-bundle.crt \
    NPM_CONFIG_PREFIX=/home/developer/.local \
    SHELL=/bin/zsh \
    ZIM_HOME=/home/developer/.config/zim \
    PATH=/opt/devenv/bin:/opt/devenv/sbin:${PATH}

# ── All dotfile configs (one layer via bind mounts) ─────
# Runs as root to avoid host file permission issues on bind mounts,
# then chown everything to dev at the end.
RUN --mount=type=bind,source=zsh,target=/tmp/src/zsh \
    --mount=type=bind,source=tmux,target=/tmp/src/tmux \
    --mount=type=bind,source=git,target=/tmp/src/git \
    --mount=type=bind,source=lazygit,target=/tmp/src/lazygit \
    --mount=type=bind,source=k9s,target=/tmp/src/k9s \
    --mount=type=bind,source=tuicr,target=/tmp/src/tuicr \
    --mount=type=bind,source=hunk,target=/tmp/src/hunk \
    mkdir -p /home/developer/.dotfiles/zsh/conf.d /home/developer/.dotfiles/zsh/themes \
    /home/developer/.dotfiles/zsh/functions /home/developer/.dotfiles/git \
    /home/developer/.config/zim /home/developer/.config/zim-modules \
    /home/developer/.config/fzf /home/developer/.config/bat \
    /home/developer/.config/btop /home/developer/.config/atuin \
    /home/developer/.config/yazi /home/developer/.config/tmux \
    /home/developer/.config/lazygit /home/developer/.config/k9s \
    /home/developer/.config/tuicr /home/developer/.config/hunk \
    /home/developer/.config/git \
    && cp /tmp/src/zsh/.zshrc /home/developer/.zshrc \
    && cp /tmp/src/zsh/.config/zim/.zimrc /home/developer/.config/zim/.zimrc \
    && cp -r /tmp/src/zsh/conf.d/. /home/developer/.dotfiles/zsh/conf.d/ \
    && cp -r /tmp/src/zsh/themes/. /home/developer/.dotfiles/zsh/themes/ \
    && cp -r /tmp/src/zsh/functions/. /home/developer/.dotfiles/zsh/functions/ \
    && cp -r /tmp/src/zsh/.config/zim-modules/. /home/developer/.config/zim-modules/ \
    && cp /tmp/src/zsh/.config/starship.toml /home/developer/.config/starship.toml \
    && cp -r /tmp/src/zsh/.config/fzf/. /home/developer/.config/fzf/ \
    && cp -r /tmp/src/zsh/.config/bat/. /home/developer/.config/bat/ \
    && cp -r /tmp/src/zsh/.config/btop/. /home/developer/.config/btop/ \
    && cp -r /tmp/src/zsh/.config/atuin/. /home/developer/.config/atuin/ \
    && cp -r /tmp/src/zsh/.config/yazi/. /home/developer/.config/yazi/ \
    && cp /tmp/src/tmux/.config/tmux/tmux.conf /home/developer/.config/tmux/tmux.conf \
    && cp /tmp/src/git/.gitconfig /home/developer/.gitconfig \
    && cp /tmp/src/git/catppuccin.gitconfig /home/developer/.dotfiles/git/catppuccin.gitconfig \
    && cp /tmp/src/git/.config/git/ignore /home/developer/.config/git/ignore \
    && cp -r /tmp/src/lazygit/.config/lazygit/. /home/developer/.config/lazygit/ \
    && cp -r /tmp/src/k9s/.config/k9s/. /home/developer/.config/k9s/ \
    && cp -r /tmp/src/tuicr/.config/tuicr/. /home/developer/.config/tuicr/ \
    && cp -r /tmp/src/hunk/.config/hunk/. /home/developer/.config/hunk/ \
    && chown -R developer:developer /home/developer/.dotfiles /home/developer/.config /home/developer/.zshrc /home/developer/.gitconfig

USER developer

# Install the pinned Kimi CLI release using the image's Python.
RUN UV_PYTHON_DOWNLOADS=never uv tool install --no-cache \
    --python /opt/devenv/bin/python3.13 'kimi-cli==1.50.0'

# ── Zimfw + TPM + bat cache (one layer) ─────────────────
# 1. zimfw install clones all modules (including zim-starship)
# 2. zim-starship only generates starship-init.zsh when init.zsh is *sourced*,
#    not during zimfw install — so we explicitly generate it via starship CLI
RUN curl -fsSL --create-dirs -o "${ZIM_HOME}/zimfw.zsh" \
    https://github.com/zimfw/zimfw/releases/download/v1.17.1/zimfw.zsh \
    && ZDOTDIR="${ZIM_HOME}" zsh -c 'source "${ZIM_HOME}/zimfw.zsh" init -q && source "${ZIM_HOME}/zimfw.zsh" install' 2>&1 \
    && starship init zsh --print-full-init > "${ZIM_HOME}/modules/zim-starship/starship-init.zsh" \
    && test -s "${ZIM_HOME}/modules/zim-starship/starship-init.zsh" \
    && git clone --depth 1 --branch v3.1.0 https://github.com/tmux-plugins/tpm \
    /home/developer/.config/tmux/plugins/tpm \
    && { /home/developer/.config/tmux/plugins/tpm/bin/install_plugins 2>&1 || true; } \
    && { bat cache --build 2>/dev/null || true; }

WORKDIR /home/developer

ENTRYPOINT ["/bin/zsh"]
CMD ["-l"]
