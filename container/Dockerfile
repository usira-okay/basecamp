# syntax=docker/dockerfile:1.7

FROM ubuntu:24.04

ARG DEV_UID=1000
ARG DEV_GID=1000
ARG NODE_VERSION_22=22
ARG NODE_VERSION_24=24
ARG NODE_VERSION_26=26
ARG CARGO_XWIN_VERSION=0.23.1

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=Asia/Taipei \
    LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8 \
    DOTNET_ROOT=/usr/share/dotnet \
    NVM_DIR=/home/developer/.nvm \
    CARGO_HOME=/home/developer/.cargo \
    RUSTUP_HOME=/home/developer/.rustup \
    HOME=/home/developer

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update \
    && apt-get install --no-install-recommends -y \
        build-essential \
        ca-certificates \
        clang \
        curl \
        file \
        g++ \
        gnupg \
        htop \
        iproute2 \
        libayatana-appindicator3-dev \
        libgtk-3-dev \
        libssl-dev \
        libwebkit2gtk-4.1-dev \
        libxdo-dev \
        librsvg2-dev \
        lld \
        llvm \
        locales \
        keychain \
        musl-tools \
        openssh-client \
        openssh-server \
        patchelf \
        pkg-config \
        python3 \
        python3-pip \
        python3-venv \
        software-properties-common \
        sudo \
        tar \
        tmux \
        unzip \
        vim \
        wget \
        xz-utils \
        zip \
        zsh \
    && add-apt-repository --yes ppa:git-core/ppa \
    && mkdir -p -m 755 /etc/apt/keyrings \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    # k6 官方 key 為明文 ASCII armored 格式（與 gh 已是 dearmor 過的 key 不同），
    # 需先用 gpg --dearmor 轉為 binary keyring 才能供 apt 使用
    && curl -fsSL https://dl.k6.io/key.gpg | gpg --dearmor \
        -o /etc/apt/keyrings/k6-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/k6-archive-keyring.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" \
        > /etc/apt/sources.list.d/k6.list \
    # Docker 官方 key 同樣為明文 ASCII armored 格式，需先用 gpg --dearmor 轉為 binary keyring 才能供 apt 使用
    && curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor \
        -o /etc/apt/keyrings/docker-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/docker-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
        > /etc/apt/sources.list.d/docker.list \
    && apt-get update \
    && apt-get install --no-install-recommends -y \
        docker-buildx-plugin \
        docker-ce-cli \
        gh \
        git \
        k6 \
    && locale-gen en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

RUN if getent group developer >/dev/null; then \
        :; \
    elif getent group "${DEV_GID}" >/dev/null; then \
        existing_group="$(getent group "${DEV_GID}" | cut -d: -f1)"; \
        if [[ "${existing_group}" == "ubuntu" ]]; then \
            groupmod --new-name developer ubuntu; \
        else \
            groupadd developer; \
        fi; \
    else \
        groupadd --gid "${DEV_GID}" developer; \
    fi \
    && if getent passwd developer >/dev/null; then \
        usermod --shell /usr/bin/zsh --gid developer developer; \
    elif getent passwd "${DEV_UID}" >/dev/null; then \
        existing_user="$(getent passwd "${DEV_UID}" | cut -d: -f1)"; \
        if [[ "${existing_user}" == "ubuntu" && "${DEV_UID}" == "1000" ]]; then \
            usermod --login developer --home /home/developer --move-home \
                --shell /usr/bin/zsh ubuntu; \
            usermod --gid developer developer; \
        else \
            echo "requested DEV_UID=${DEV_UID} is already used by ${existing_user}" >&2; \
            exit 1; \
        fi; \
    else \
        useradd \
            --uid "${DEV_UID}" \
            --gid developer \
            --create-home \
            --shell /usr/bin/zsh \
            developer; \
    fi \
    && passwd --delete developer \
    && printf 'developer ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/developer \
    && chmod 0440 /etc/sudoers.d/developer \
    && chown developer:developer /home/developer \
    && install -d -o developer -g developer -m 0755 \
        /home/developer/.local \
        /home/developer/.local/bin \
        /home/developer/.local/share \
        /home/developer/.cargo

# 快取 dotnet-install.sh 的下載暫存檔，避免每次建置都重新下載各版本安裝包
RUN --mount=type=cache,target=/tmp/dotnet-cache \
    curl -sSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh && \
    export TMPDIR=/tmp/dotnet-cache && \
    bash /tmp/dotnet-install.sh --channel 3.1 --install-dir /opt/dotnet && \
    bash /tmp/dotnet-install.sh --channel 6.0 --install-dir /opt/dotnet && \
    bash /tmp/dotnet-install.sh --channel 8.0 --install-dir /opt/dotnet && \
    bash /tmp/dotnet-install.sh --channel 9.0 --install-dir /opt/dotnet && \
    bash /tmp/dotnet-install.sh --channel 10.0 --install-dir /opt/dotnet && \
    rm -f /tmp/dotnet-install.sh

ENV DOTNET_ROOT="/opt/dotnet"
ENV PATH="/opt/dotnet:${PATH}"

USER developer

RUN git clone --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "${HOME}/.oh-my-zsh" \
    && git clone --depth=1 https://github.com/romkatv/powerlevel10k.git \
        "${HOME}/.oh-my-zsh/custom/themes/powerlevel10k" \
    && cp "${HOME}/.oh-my-zsh/templates/zshrc.zsh-template" "${HOME}/.zshrc"

RUN mkdir -p "${NVM_DIR}" \
    && curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash \
    && printf '%s\n' \
        '@agentclientprotocol/codex-acp' \
        '@agentclientprotocol/claude-agent-acp' \
        > "${NVM_DIR}/default-packages" \
    && source "${NVM_DIR}/nvm.sh" \
    && nvm install "${NODE_VERSION_22}" \
    && nvm install "${NODE_VERSION_24}" \
    && nvm install "${NODE_VERSION_26}" \
    && nvm alias default "${NODE_VERSION_26}" \
    && ln -sfn "${NVM_DIR}/versions/node/$(nvm version "${NODE_VERSION_26}")" "${NVM_DIR}/current"

ENV PATH=/home/developer/.nvm/current/bin:/home/developer/.cargo/bin:/home/developer/.local/bin:/usr/share/dotnet:${PATH}

# 快取 cargo registry 與 git 下載以加速原生編譯；--mount 的 uid/gid 不支援 ARG 展開，
# 故寫死數值，需與 DEV_UID/DEV_GID 預設值 (1000) 保持一致
RUN --mount=type=cache,target=/home/developer/.cargo/registry,uid=1000,gid=1000 \
    --mount=type=cache,target=/home/developer/.cargo/git,uid=1000,gid=1000 \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
        sh -s -- -y --profile minimal --default-toolchain stable \
    && rustup component add rustfmt clippy \
    && rustup target add x86_64-pc-windows-msvc x86_64-unknown-linux-musl \
    && cargo install --locked tauri-cli \
    && cargo install --locked --version "${CARGO_XWIN_VERSION}" cargo-xwin

RUN --mount=type=cache,target=/home/developer/.cargo/registry,uid=1000,gid=1000 \
    --mount=type=cache,target=/home/developer/.cargo/git,uid=1000,gid=1000 \
    cargo install git_worktree_copse

RUN curl -LsSf https://astral.sh/uv/install.sh | sh

RUN curl -fsSL https://gh.io/copilot-install | bash
RUN curl -fsSL https://claude.ai/install.sh | bash
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash
RUN curl -fsSL https://chatgpt.com/codex/install.sh | sh

RUN git clone --depth=1 https://github.com/junegunn/fzf.git "${HOME}/.fzf" \
    && "${HOME}/.fzf/install" --key-bindings --completion --no-update-rc

USER root

COPY compose-entrypoint.sh /usr/local/bin/compose-entrypoint.sh

RUN sed -i 's/\r$//' \
        /usr/local/bin/compose-entrypoint.sh \
    && chmod 0755 /usr/local/bin/compose-entrypoint.sh \
    && usermod --shell /usr/bin/zsh developer \
    && install -d -m 0755 -o developer -g developer /home/developer/.config/powerlevel10k \
    && install -d -m 0755 /etc/ssh/authorized_keys \
    && install -d -m 0755 /run/sshd \
    && install -d -m 0755 /mnt/host-ssh \
    && install -d -m 0775 -o developer -g developer /workspace

WORKDIR /workspace

EXPOSE 22

ENTRYPOINT ["/usr/local/bin/compose-entrypoint.sh"]
