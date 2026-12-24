# Shared tools for CVE scans, browser tests and code review.
# docker build -t coder-workflows:local -f images/workflows/ubuntu.Dockerfile images/workflows
FROM codercom/oss-dogfood:26.04

ARG TRIVY_VERSION=0.69.3
ARG GH_VERSION=2.107.0
ARG CODER_VERSION=2.39.6
ARG CLAUDE_CODE_VERSION=2.1.341

USER root
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright \
	E2E_HOME=/opt/integration-e2e \
	E2E_MODULES=/opt/integration-e2e/node_modules \
	FACTORY_VENV=/opt/factory-venv \
	DEBIAN_FRONTEND=noninteractive \
	DISABLE_AUTOUPDATER=1

# System packages and the pinned release binaries.
RUN apt-get update \
	&& apt-get install -y --no-install-recommends \
		ffmpeg imagemagick python3-venv unzip \
		fonts-liberation fonts-noto-color-emoji fonts-dejavu-core \
	&& encoders="$(ffmpeg -hide_banner -encoders 2>/dev/null)" \
	&& for enc in libvpx-vp9 libx264; do echo "$encoders" | grep -q " $enc " || { echo "ffmpeg lacks $enc" >&2; exit 1; }; done \
	&& case "$(dpkg --print-architecture)" in amd64) trivy_arch=64bit; gh_arch=amd64 ;; arm64) trivy_arch=ARM64; gh_arch=arm64 ;; *) exit 1 ;; esac \
	&& cd /tmp \
	&& t="trivy_${TRIVY_VERSION}_Linux-${trivy_arch}.tar.gz" \
	&& curl -fsSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/$t" \
	&& curl -fsSL "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_checksums.txt" | grep " $t\$" | sha256sum -c - \
	&& tar -xzf "$t" -C /usr/local/bin trivy \
	&& g="gh_${GH_VERSION}_linux_${gh_arch}.tar.gz" \
	&& curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/$g" \
	&& curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_checksums.txt" | grep " $g\$" | sha256sum -c - \
	&& tar -xzf "$g" && install -m 755 "gh_${GH_VERSION}_linux_${gh_arch}/bin/gh" /usr/local/bin/gh \
	&& c="coder_${CODER_VERSION}_linux_${gh_arch}.tar.gz" \
	&& curl -fsSLO "https://github.com/coder/coder/releases/download/v${CODER_VERSION}/$c" \
	&& mkdir coder-cli && tar -xzf "$c" -C coder-cli && install -m 755 coder-cli/coder /usr/local/bin/coder \
	&& apt-get clean \
	&& rm -rf /var/lib/apt/lists/* /tmp/*

# The e2e runner's packages from its lockfile, then the Chromium build that
# Playwright (and so e2e) launches, with its system libraries.
COPY package.json package-lock.json /opt/integration-e2e/
RUN export PATH="/opt/mise/data/installs/node/$(ls /opt/mise/data/installs/node | sort -V | tail -1)/bin:$PATH" \
	&& cd "$E2E_HOME" \
	&& npm ci --no-audit --no-fund \
	&& npx --no-install playwright install --with-deps chromium \
	&& chmod -R a+rX "$PLAYWRIGHT_BROWSERS_PATH" "$E2E_HOME" \
	&& apt-get clean \
	&& rm -rf /var/lib/apt/lists/* /root/.npm /tmp/*

# Claude Code for the PR review and the factory's agents, into the node the
# image already has (the base's npm prefix is a per-user folder).
RUN export PATH="/opt/mise/data/installs/node/$(ls /opt/mise/data/installs/node | sort -V | tail -1)/bin:$PATH" \
	&& npm install -g --prefix /usr/local --no-fund --no-audit --allow-scripts=@anthropic-ai/claude-code "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" \
	&& rm -rf /root/.npm /tmp/*

COPY requirements.txt /opt/inventory-requirements.txt
RUN python3 -m venv "$FACTORY_VENV" \
	&& "$FACTORY_VENV/bin/pip" install --no-cache-dir -q -r /opt/inventory-requirements.txt \
	&& chmod -R a+rX "$FACTORY_VENV"

RUN trivy --version | head -n 1 \
	&& gh --version | head -n 1 \
	&& coder version | head -n 1 \
	&& ffmpeg -version | head -n 1 \
	&& ls "$PLAYWRIGHT_BROWSERS_PATH" \
	&& ls "$E2E_MODULES/.bin/e2e"

USER coder
