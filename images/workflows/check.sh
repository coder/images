#!/usr/bin/env bash
# Smoke test of the coder-workflows image: runs each tool for real, as the
# workspace user, with no network and nothing installed. The workflow runs it
# in the built image; run it by hand with
#   docker run --rm --network none -v "$PWD/images/workflows/check.sh:/check.sh:ro" \
#     --entrypoint /bin/bash coder-workflows:local /check.sh
set -euo pipefail

[ "$(id -un)" = coder ] || { echo "runs as $(id -un), not coder" >&2; exit 1; }
[ "$PLAYWRIGHT_BROWSERS_PATH" = /opt/ms-playwright ] || { echo "PLAYWRIGHT_BROWSERS_PATH is $PLAYWRIGHT_BROWSERS_PATH" >&2; exit 1; }
[ "$E2E_MODULES" = /opt/integration-e2e/node_modules ] || { echo "E2E_MODULES is $E2E_MODULES" >&2; exit 1; }

# sed reads all of its input: head would close the pipe early and fail under pipefail.
first() { "$@" 2>&1 | sed -n 1p; }

for tool in git gh go node npm bun terraform crane jq python3 curl unzip shellcheck rg yq actionlint \
	trivy ffmpeg convert coder claude; do
	command -v "$tool" > /dev/null || { echo "missing $tool" >&2; exit 1; }
done
first trivy --version
first gh --version
first coder version
first claude --version
first crane version
first terraform version
first shellcheck --version
first ffmpeg -version

# Credentials and private code do not belong in the image.
if env | grep -Eq '^(GH_TOKEN|GITHUB_TOKEN|ANTHROPIC_(AUTH_TOKEN|API_KEY)|CODER_SESSION_TOKEN)='; then
	echo "a credential is set in the image" >&2
	exit 1
fi
[ ! -e "$HOME/.config/gh/hosts.yml" ] || { echo "gh is logged in" >&2; exit 1; }
[ ! -e "$HOME/factory" ] && [ ! -e "$HOME/registry" ] || { echo "a repository is in the image" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

# factory: the inventory's parser.
"$FACTORY_VENV/bin/python" -c 'import hcl2, io; print("python-hcl2", hcl2.load(io.StringIO("a = 1")))'

# integration-e2e: the lockfile's packages resolve through the link run.sh makes, the e2e CLI
# runs, and Playwright's Chromium renders a page.
ln -s "$E2E_MODULES" node_modules
"$E2E_MODULES/.bin/e2e" --version
cat > shot.mjs << 'JS'
import { chromium } from 'playwright'
const browser = await chromium.launch()
const page = await browser.newPage()
await page.setContent('<h1>image check passed</h1>')
if ((await page.textContent('h1')) !== 'image check passed') throw new Error('page did not render')
await page.screenshot({ path: 'shot.png' })
console.log('chromium', browser.version())
await browser.close()
JS
node shot.mjs
test -s shot.png

# ffmpeg: both encoders the proof videos need.
ffmpeg -v error -f lavfi -i testsrc=duration=1:size=160x120:rate=10 -c:v libvpx-vp9 -y proof.webm
ffmpeg -v error -f lavfi -i testsrc=duration=1:size=160x120:rate=10 -c:v libx264 -pix_fmt yuv420p -y proof.mp4
test -s proof.webm && test -s proof.mp4
convert shot.png -resize 50% small.png
test -s small.png

# registry checks: terraform and shellcheck on a throwaway module.
printf 'variable "a" {\n  type = string\n}\n' > main.tf
terraform fmt -check main.tf
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "$1"\n' > ok.sh
shellcheck ok.sh
echo "image check passed"
