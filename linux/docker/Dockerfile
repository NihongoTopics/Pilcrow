FROM swift:6.2-noble
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libgtk-4-dev libadwaita-1-dev libwebkitgtk-6.0-dev libssl-dev libsqlite3-dev libgdk-pixbuf-2.0-dev \
    xvfb xdotool imagemagick x11-utils fonts-noto-core fonts-noto-cjk fonts-dejavu-core dbus-x11 \
    protobuf-compiler pkg-config at-spi2-core librsvg2-common fonts-texgyre fonts-urw-base35 openbox && rm -rf /var/lib/apt/lists/*
