# Outils officiels Tizen (CLI de Tizen Studio) pour signer et installer l'appli Nomad sur une
# télé Samsung en mode développeur. Utilisé par tv/samsung/install.sh.
FROM debian:trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      openjdk-21-jre-headless ca-certificates wget zip unzip python3 procps pciutils locales libncurses6 \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash tizen
USER tizen
WORKDIR /home/tizen
RUN wget -q https://download.tizen.org/sdk/Installer/tizen-studio_6.1/web-cli_Tizen_Studio_6.1_ubuntu-64.bin -O /tmp/cli.bin \
    && chmod +x /tmp/cli.bin && /tmp/cli.bin --accept-license /home/tizen/tizen-studio && rm -f /tmp/cli.bin
ENV PATH=/home/tizen/tizen-studio/tools/ide/bin:/home/tizen/tizen-studio/tools:$PATH
