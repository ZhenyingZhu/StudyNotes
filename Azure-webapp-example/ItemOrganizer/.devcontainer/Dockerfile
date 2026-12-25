ARG WORKSPACE_BASE_IMAGE
FROM ${WORKSPACE_BASE_IMAGE}

ARG DOTNET_SDK_VERSION=10.0.404
ARG DOTNET_EF_VERSION=10.0.1
ARG NODE_VERSION=22.16.0
ARG PNPM_VERSION=10.11.0
ARG AZURE_CLI_VERSION=2.78.0
ARG BICEP_VERSION=v0.37.4
ARG TARGETARCH
ARG DOWNLOAD_SOURCES_HASH

ENV DOTNET_ROOT=/usr/share/dotnet
ENV PATH=/usr/share/dotnet:/home/node/.dotnet/tools:/usr/local/bin:${PATH}
ENV DOTNET_CLI_TELEMETRY_OPTOUT=1
ENV DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=true
ENV ARTIFACTS_CREDENTIALPROVIDER_MSAL_FILECACHE_ENABLED=false
ENV ARTIFACTS_CREDENTIALPROVIDER_MSAL_ALLOW_BROKER=false

USER root
RUN --mount=type=secret,id=download_sources,required=true \
    --mount=type=secret,id=download_auth \
    --mount=type=secret,id=apt_auth \
    --mount=type=secret,id=custom_ca \
    --mount=type=bind,source=scripts/linux_containers/start-environment.sh,target=/tmp/start-environment.sh \
    --mount=type=bind,source=scripts/linux_containers/tool-versions.conf,target=/tmp/tool-versions.conf \
    bash -euo pipefail -c '\
    source /tmp/start-environment.sh; \
    test -n "$DOWNLOAD_SOURCES_HASH"; \
    load_sources /run/secrets/download_sources; \
    source /tmp/tool-versions.conf; \
    require_sources WORKSPACE_APT_URI WORKSPACE_APT_SECURITY_URI AZURE_CLI_APT_URI AZURE_CLI_SIGNING_KEY_URI; \
    case "$TARGETARCH" in amd64|arm64) ;; *) fail "Unsupported container architecture."; exit 1 ;; esac; \
    require_sources DOTNET_INSTALL_SCRIPT_URI DOTNET_INSTALL_FEED_URI BICEP_RELEASE_BASE_URI NUGET_CREDENTIAL_PROVIDER_BASE_URI NPM_CREDENTIAL_PROVIDER_REGISTRY_URI; \
    if [ -f /run/secrets/custom_ca ]; then \
      install -m 0644 /run/secrets/custom_ca /usr/local/share/ca-certificates/custom-ca.crt; \
      update-ca-certificates; \
    fi; \
    mkdir -p /tmp/itemorganizer-apt/lists/partial; \
    printf "Types: deb\nURIs: %s\nSuites: bookworm bookworm-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n\nTypes: deb\nURIs: %s\nSuites: bookworm-security\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n" \
      "$(source_address WORKSPACE_APT_URI)" "$(source_address WORKSPACE_APT_SECURITY_URI)" > /tmp/itemorganizer-apt/sources; \
    mv /tmp/itemorganizer-apt/sources /tmp/itemorganizer-apt/sources.sources; \
    apt_get() { apt-get -o Dir::Etc::sourcelist=/tmp/itemorganizer-apt/sources.sources \
      -o Dir::Etc::sourceparts=- -o Dir::State::lists=/tmp/itemorganizer-apt/lists \
      -o Dir::Etc::netrc=/run/secrets/apt_auth -o Dir::Etc::netrcparts=- "$@"; }; \
    apt_get update; \
    apt_get install -y --no-install-recommends ca-certificates curl git gnupg jq python3 tar unzip util-linux \
      libnss3 libnspr4 libatk1.0-0 libatk-bridge2.0-0 libdrm2 libxkbcommon0 libxcomposite1 \
      libxdamage1 libxfixes3 libxrandr2 libgbm1 libasound2 libatspi2.0-0 libx11-6 libxcb1 \
      libxext6 libcups2 libpango-1.0-0 libcairo2 libicu72 libssl3 fonts-liberation fonts-noto-color-emoji; \
    auth=""; if [ -f /run/secrets/download_auth ]; then auth=/run/secrets/download_auth; fi; \
    download AZURE_CLI_SIGNING_KEY_URI /tmp/microsoft.asc "$auth"; \
    gpg --batch --yes --dearmor --output /usr/share/keyrings/microsoft-archive-keyring.gpg /tmp/microsoft.asc; \
    printf "\nTypes: deb\nURIs: %s\nSuites: bookworm\nComponents: main\nArchitectures: %s\nSigned-By: /usr/share/keyrings/microsoft-archive-keyring.gpg\n" \
      "$(source_address AZURE_CLI_APT_URI)" "$TARGETARCH" >> /tmp/itemorganizer-apt/sources.sources; \
    apt_get update; \
    apt_get install -y --no-install-recommends "azure-cli=${AZURE_CLI_VERSION}-1~bookworm"; \
    find /etc/apt/sources.list.d -maxdepth 1 -type f \( -name "*.list" -o -name "*.sources" \) -delete; \
    rm -f /etc/apt/sources.list /tmp/microsoft.asc; \
    rm -rf /tmp/itemorganizer-apt; \
    '

RUN --mount=type=secret,id=download_sources,required=true \
    --mount=type=secret,id=download_auth \
    --mount=type=bind,source=scripts/linux_containers/start-environment.sh,target=/tmp/start-environment.sh \
    bash -euo pipefail -c '\
    source /tmp/start-environment.sh; \
    test -n "$DOWNLOAD_SOURCES_HASH"; \
    load_sources /run/secrets/download_sources; \
    auth=""; if [ -f /run/secrets/download_auth ]; then auth=/run/secrets/download_auth; fi; \
    download DOTNET_INSTALL_SCRIPT_URI /tmp/dotnet-install.sh "$auth"; \
    architecture="$TARGETARCH"; if [ "$architecture" = amd64 ]; then architecture=x64; fi; \
    bash /tmp/dotnet-install.sh --version "$DOTNET_SDK_VERSION" --architecture "$architecture" \
      --install-dir /usr/share/dotnet --azure-feed "$(source_address DOTNET_INSTALL_FEED_URI)" --no-path; \
    ln -s /usr/share/dotnet/dotnet /usr/local/bin/dotnet; \
    test "$(dotnet --version)" = "$DOTNET_SDK_VERSION"; \
    test "$(node --version)" = "v$NODE_VERSION"; test "$(pnpm --version)" = "$PNPM_VERSION"; \
    rm -f /tmp/dotnet-install.sh; \
    '

RUN --mount=type=secret,id=download_sources,required=true \
    --mount=type=secret,id=download_auth \
    --mount=type=bind,source=scripts/linux_containers/start-environment.sh,target=/tmp/start-environment.sh \
    --mount=type=bind,source=scripts/linux_containers/tool-versions.conf,target=/tmp/tool-versions.conf \
    bash -euo pipefail -c '\
    source /tmp/start-environment.sh; \
    test -n "$DOWNLOAD_SOURCES_HASH"; \
    load_sources /run/secrets/download_sources; \
    source /tmp/tool-versions.conf; \
    auth=""; if [ -f /run/secrets/download_auth ]; then auth=/run/secrets/download_auth; fi; \
    export CURL_HOME=/tmp/itemorganizer-artifact-curl; \
    mkdir -p "$CURL_HOME"; printf "http1.1\n" > "$CURL_HOME/.curlrc"; \
    architecture="$TARGETARCH"; if [ "$architecture" = amd64 ]; then architecture=x64; fi; \
    download BICEP_RELEASE_BASE_URI /usr/local/bin/bicep "$auth" "$BICEP_VERSION" "$TARGETARCH"; chmod +x /usr/local/bin/bicep; \
    bicep --version | grep -F "Bicep CLI version ${BICEP_VERSION#v} "; \
    download NUGET_CREDENTIAL_PROVIDER_BASE_URI /tmp/credprovider.tar.gz "$auth" "$NUGET_CREDENTIAL_PROVIDER_VERSION" "$TARGETARCH"; \
    hash_key="NUGET_CREDENTIAL_PROVIDER_${TARGETARCH^^}_SHA256"; \
    printf "%s  /tmp/credprovider.tar.gz\n" "${!hash_key}" | sha256sum --check --status; \
    mkdir -p /home/node/.nuget; tar -xzf /tmp/credprovider.tar.gz -C /home/node/.nuget; \
    chmod +x /home/node/.nuget/plugins/netcore/CredentialProvider.Microsoft/CredentialProvider.Microsoft; \
    npm_registry="$(source_address NPM_CREDENTIAL_PROVIDER_REGISTRY_URI)"; \
    test "$(npm view "@microsoft/artifacts-npm-credprovider@$NPM_CREDENTIAL_PROVIDER_VERSION" dist.integrity \
      --registry "$npm_registry" --userconfig /dev/null --strict-ssl=true)" = "$NPM_CREDENTIAL_PROVIDER_INTEGRITY"; \
    npm install --global "@microsoft/artifacts-npm-credprovider@$NPM_CREDENTIAL_PROVIDER_VERSION" \
      --registry "$npm_registry" --userconfig /dev/null --strict-ssl=true --ignore-scripts; \
    npm_root="$(npm root --global)"; \
    node -e "const fs=require(\"node:fs\"),r=require(\"node:module\").createRequire(process.argv[1]),p=r(process.argv[2]); if(!fs.existsSync(p.credProviderPath)) process.exit(1)" \
      "$npm_root/@microsoft/artifacts-npm-credprovider/package.json" "@microsoft/artifacts-credprovider-linux-$architecture"; \
    artifacts-npm-credprovider --help; \
    install -d -o node -g node /home/node/.nuget/packages /home/node/.local/share/pnpm/store /home/node/.dotnet/tools; \
    chown -R node:node /home/node/.nuget /home/node/.dotnet /home/node/.local; \
    rm -f /tmp/credprovider.tar.gz; \
    rm -rf /tmp/itemorganizer-artifact-curl; \
    '
USER node
