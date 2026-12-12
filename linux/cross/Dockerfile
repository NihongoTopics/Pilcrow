FROM --platform=linux/arm64 swift:6.2.4-noble AS armswift
FROM swift:6.2-noble
COPY --from=armswift /usr/lib/swift /opt/swift-aarch64/usr/lib/swift
COPY --from=armswift /usr/lib/swift_static /opt/swift-aarch64/usr/lib/swift_static
RUN sed -i 's/^Types: deb$/Types: deb\nArchitectures: amd64/' /etc/apt/sources.list.d/ubuntu.sources && \
    printf 'Types: deb\nURIs: http://ports.ubuntu.com/ubuntu-ports/\nSuites: noble noble-updates noble-security\nComponents: main universe restricted multiverse\nArchitectures: arm64\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' > /etc/apt/sources.list.d/ports.sources && \
    dpkg --add-architecture arm64 && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libgtk-4-dev:arm64 libadwaita-1-dev:arm64 libwebkitgtk-6.0-dev:arm64 libssl-dev:arm64 libsqlite3-dev:arm64 \
    libgdk-pixbuf-2.0-dev:arm64 libc6-dev:arm64 libstdc++-13-dev:arm64 libgcc-13-dev:arm64 libcurl4t64:arm64 libxml2:arm64 \
    gcc-aarch64-linux-gnu pkg-config protobuf-compiler qemu-user curl \
    && rm -rf /var/lib/apt/lists/*
