# UBUNTU_VERSION is pinned to noble via UBUNTU_VERSION_OVERRIDES in
# scripts/images.sh because Microsoft's devcontainers/universal image does
# not yet publish a resolute (26.04) tag. See coder/images#335.
ARG UBUNTU_VERSION=noble
FROM mcr.microsoft.com/devcontainers/universal:${UBUNTU_VERSION}

USER root

# Upgrade packages from the upstream image, which can lag behind Ubuntu
RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends --no-install-suggests && \
    rm -rf /var/lib/apt/lists/*

COPY first-run-notice.txt /usr/local/etc/vscode-dev-containers/

# Remove Conda to avoid any license issues
RUN rm -R /opt/conda && \
    rm /usr/local/etc/vscode-dev-containers/conda-notice.txt

# Remove Oryx, the Codespaces build tool. It bundles its own copy of the
# ASP.NET Core runtime, which an apt upgrade cannot update.
RUN rm -R /usr/local/oryx /usr/local/buildscriptgen

# Install Chrome for AI Browser Testing
RUN yes | npx playwright install chrome

# Disable PHP session upload progress tracking for every installed version,
# and fail the build if any version still reports it as enabled.
RUN for php_dir in /usr/local/php/[0-9]*; do \
        echo "session.upload_progress.enabled=0" >"${php_dir}/ini/conf.d/session.ini" && \
        "${php_dir}/bin/php" -r 'exit((int) ini_get("session.upload_progress.enabled"));' || exit 1; \
    done

# Rename the upstream `codespace` user to `coder` so we preserve the
# existing home directory and shell environment provided by the base image.
RUN usermod -l coder codespace && \
    groupmod -n coder codespace && \
    usermod -d /home/coder -m coder && \
    usermod -aG docker,sudo coder && \
    sed -i \
        -e 's#/home/codespace#/home/coder#g' \
        -e 's#^export PATH=#export PATH=${PATH:+$PATH:}#' \
        /etc/profile.d/00-restore-env.sh && \
    sed -i \
        -e 's#codespace#coder#g' \
        -e 's#/home/codespace#/home/coder#g' \
        /etc/sudoers.d/codespace && \
    mv /etc/sudoers.d/codespace /etc/sudoers.d/coder && \
    echo "coder ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/nopasswd && \
    chmod 0440 /etc/sudoers.d/coder /etc/sudoers.d/nopasswd

USER coder

# Update npm within its major version for every nvm Node.js version, because
# the npm that ships with Node.js can lag behind npm releases.
RUN for node_dir in /usr/local/share/nvm/versions/node/*; do \
        npm_major="$("${node_dir}/bin/npm" --version | cut -d. -f1)" && \
        PATH="${node_dir}/bin:${PATH}" npm install -g "npm@${npm_major}" || exit 1; \
    done

# Update the bundled net-imap gem for every installed Ruby, and remove the
# version that shipped with Ruby.
RUN for ruby_dir in /usr/local/rubies/[0-9]*; do \
        "${ruby_dir}/bin/gem" update net-imap --no-document && \
        "${ruby_dir}/bin/gem" cleanup net-imap || exit 1; \
    done
