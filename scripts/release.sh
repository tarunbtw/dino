#!/bin/bash
# ==============================================================================
# Dino Automated Release & Homebrew Distribution Script
#
# Usage:
#   ./scripts/release.sh [version]
#
# Examples:
#   ./scripts/release.sh 0.42
#   ./scripts/release.sh 0.41.1
# ==============================================================================

set -euo pipefail

# Ensure script is run from project root
cd "$(dirname "$0")/.."
PROJECT_ROOT="$(pwd)"
TAP_DIR="${TAP_DIR:-$HOME/projects/homebrew-tap}"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ] || [ "${1:-}" = "help" ]; then
  echo "Usage: ./scripts/release.sh [version]"
  echo "Examples: ./scripts/release.sh 0.68   |   ./scripts/release.sh 0.68.1"
  exit 0
fi

RELEASE_SUCCESS=false
PRE_RELEASE_HEAD=$(git rev-parse HEAD)
PRE_RELEASE_TAP_HEAD=$(git -C "$TAP_DIR" rev-parse HEAD 2>/dev/null || true)
CREATED_RELEASE_COMMIT=false
CREATED_LOCAL_TAG=false
PUSHED_DINO=false
ZIP_PATH=""
BUILT_APP=""

cleanup_build_artifacts() {
  if [ -x "$LSREGISTER" ]; then
    for target_dir in "$PROJECT_ROOT/build" "$PROJECT_ROOT/dist/staging" "$HOME/Library/Developer/Xcode/DerivedData"/dino-*; do
      if [ -d "$target_dir" ]; then
        find "$target_dir" -name "*.app" -type d -prune 2>/dev/null | while read -r app_path; do
          if [ -n "$app_path" ]; then
            "$LSREGISTER" -u "$app_path" 2>/dev/null || true
          fi
        done
      fi
    done
    "$LSREGISTER" -gc 2>/dev/null || true
  fi

  rm -rf "$PROJECT_ROOT/dist/staging" "$PROJECT_ROOT/build"
  rm -rf "$HOME/Library/Developer/Xcode/DerivedData"/dino-*
}

rollback_on_failure() {
  if [ "$RELEASE_SUCCESS" = "false" ]; then
    cd "$PROJECT_ROOT"
    echo "" >&2
    echo "⚠️  Release aborted or failed. Rolling back local changes..." >&2
    if [ "$PUSHED_DINO" = "false" ]; then
      if [ "$CREATED_LOCAL_TAG" = "true" ] && [ -n "${NEW_VERSION:-}" ]; then
        git tag -d "v${NEW_VERSION}" >/dev/null 2>&1 || true
      fi
      if [ "$CREATED_RELEASE_COMMIT" = "true" ]; then
        git reset --hard "$PRE_RELEASE_HEAD" >/dev/null 2>&1 || true
      else
        git checkout -- dino.xcodeproj/project.pbxproj dino/Services/DinoVersion.swift packaging/homebrew/dino.rb appcast.json sdks/typescript/package.json sdks/typescript/bin/dino.js sdks/python/pyproject.toml sdks/python/dino_browser/__init__.py 2>/dev/null || true
      fi
    else
      echo "⚠️  Note: main and v${NEW_VERSION} were already pushed to origin before failure." >&2
    fi
    # Restore tap repository cleanly unless its release bump already pushed
    if [ -d "$TAP_DIR" ] && [ -n "${PRE_RELEASE_TAP_HEAD:-}" ]; then
      git -C "$TAP_DIR" reset --hard "$PRE_RELEASE_TAP_HEAD" >/dev/null 2>&1 || git -C "$TAP_DIR" checkout -- Casks/dino.rb 2>/dev/null || true
    fi
    # Unregister and clean staging, build, and DerivedData directories
    cleanup_build_artifacts
    if [ -n "$ZIP_PATH" ] && [ -f "$ZIP_PATH" ]; then
      rm -f "$ZIP_PATH"
    fi
    echo "==> Working trees cleanly restored to pre-release state." >&2
  fi
}

trap rollback_on_failure EXIT

# 1. Version & Monotonic Build Determination
CURRENT_VERSION=$(grep 'version "' packaging/homebrew/dino.rb | head -n1 | sed -E 's/.*version "([^"]+)".*/\1/')
CURRENT_BUILD=$(grep 'public static let build' dino/Services/DinoVersion.swift | head -n1 | sed -E 's/.*"([0-9]+)".*/\1/')
CURRENT_BUILD="${CURRENT_BUILD:-0}"
NEW_BUILD=$((CURRENT_BUILD + 1))

if [ -n "${1:-}" ]; then
  NEW_VERSION="$1"
else
  # Auto-bump last version component (e.g. 0.41.1 -> 0.41.2, 0.67 -> 0.68)
  MAJOR=$(echo "$CURRENT_VERSION" | cut -d. -f1)
  MINOR=$(echo "$CURRENT_VERSION" | cut -d. -f2)
  PATCH=$(echo "$CURRENT_VERSION" | cut -d. -f3 -s)
  if [ -n "$PATCH" ]; then
    NEW_PATCH=$((PATCH + 1))
    NEW_VERSION="${MAJOR}.${MINOR}.${NEW_PATCH}"
  else
    NEW_MINOR=$((MINOR + 1))
    NEW_VERSION="${MAJOR}.${NEW_MINOR}"
  fi
  echo "==> No version specified. Auto-bumping from ${CURRENT_VERSION} to ${NEW_VERSION}"
fi

if ! [[ "$NEW_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  echo "❌ Error: Invalid version '$NEW_VERSION'. Expected semantic format like 0.68 or 0.68.1." >&2
  exit 1
fi

echo "=========================================================="
echo "  Dino Release Pipeline: v${NEW_VERSION} (build ${NEW_BUILD})"
echo "  Previous Version:      v${CURRENT_VERSION} (build ${CURRENT_BUILD})"
echo "=========================================================="

# 2. Pre-flight Validation
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$CURRENT_BRANCH" != "main" ]; then
  echo "❌ Error: Release must run from 'main' (currently on '$CURRENT_BRANCH'). Run 'git checkout main && git pull --ff-only origin main' first." >&2
  exit 1
fi

if [ ! -d "$TAP_DIR/Casks" ]; then
  echo "❌ Error: Homebrew tap directory not found at $TAP_DIR" >&2
  exit 1
fi

if [ ! -f "$TAP_DIR/Casks/dino.rb" ]; then
  echo "❌ Error: $TAP_DIR/Casks/dino.rb not found" >&2
  exit 1
fi

# Ensure dino repo is clean
if [ -n "$(git status --porcelain)" ]; then
  echo "❌ Error: Dino repository has uncommitted changes. Please commit or stash them first." >&2
  exit 1
fi

# Ensure tap repo is clean and on main
TAP_BRANCH=$(git -C "$TAP_DIR" rev-parse --abbrev-ref HEAD)
if [ "$TAP_BRANCH" != "main" ]; then
  echo "❌ Error: Homebrew tap must be on 'main' (currently on '$TAP_BRANCH')." >&2
  exit 1
fi

if [ -n "$(cd "$TAP_DIR" && git status --porcelain)" ]; then
  echo "❌ Error: $TAP_DIR has uncommitted changes. Please clean or commit them first." >&2
  exit 1
fi

# Ensure remotes are reachable and neither main branch nor version tag conflicts
echo "==> Verifying origin sync and release tag availability..."
git fetch origin main --tags
if ! git merge-base --is-ancestor origin/main HEAD; then
  echo "❌ Error: Local 'main' is behind or diverged from 'origin/main'. Run 'git pull --ff-only origin main' first." >&2
  exit 1
fi

if git rev-parse "refs/tags/v${NEW_VERSION}" >/dev/null 2>&1 || git ls-remote --exit-code --tags origin "refs/tags/v${NEW_VERSION}" >/dev/null 2>&1; then
  echo "❌ Error: Tag v${NEW_VERSION} already exists locally or on origin." >&2
  exit 1
fi

git -C "$TAP_DIR" fetch origin main
if ! git -C "$TAP_DIR" merge-base --is-ancestor origin/main HEAD; then
  echo "❌ Error: Homebrew tap local 'main' is behind 'origin/main'. Pull tap changes first." >&2
  exit 1
fi

echo "==> Running full verification suite (./scripts/test.sh) before releasing..."
"$PROJECT_ROOT/scripts/test.sh"

# 3. Version & Build Update in project.pbxproj, DinoVersion.swift, local packaging, tap, and SDKs
echo "==> Updating version numbers to ${NEW_VERSION} (build ${NEW_BUILD})..."
sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = ${NEW_VERSION};/g" dino.xcodeproj/project.pbxproj
sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = ${NEW_BUILD};/g" dino.xcodeproj/project.pbxproj
sed -i '' -E "s/static let version = \"[0-9.]+\"/static let version = \"${NEW_VERSION}\"/g" dino/Services/DinoVersion.swift
sed -i '' -E "s/static let build = \"[0-9]+\"/static let build = \"${NEW_BUILD}\"/g" dino/Services/DinoVersion.swift
sed -i '' -E "s/version \"[0-9.]+\"/version \"${NEW_VERSION}\"/g" packaging/homebrew/dino.rb

# SDK versions (standardize to SemVer for npm and pip)
if [[ "$NEW_VERSION" =~ \.[0-9]+\.[0-9]+ ]]; then
  SDK_VERSION="${NEW_VERSION}"
else
  SDK_VERSION="${NEW_VERSION}.0"
fi
sed -i '' -E "s/\"version\": \"[0-9.]+\"/\"version\": \"${SDK_VERSION}\"/g" sdks/typescript/package.json
sed -i '' -E "s/const DINO_VERSION = '[0-9.]+';/const DINO_VERSION = '${NEW_VERSION}';/g" sdks/typescript/bin/dino.js
sed -i '' -E "s/version = \"[0-9.]+\"/version = \"${SDK_VERSION}\"/g" sdks/python/pyproject.toml
sed -i '' -E "s/__version__ = \"[0-9.]+\"/__version__ = \"${SDK_VERSION}\"/g" sdks/python/dino_browser/__init__.py

echo "==> Testing and rebuilding TypeScript SDK..."
(cd "$PROJECT_ROOT/sdks/typescript" && ([ -d node_modules ] || npm ci --no-audit --no-fund) && npm test)

# 4. Clean & Build Release via Xcode (Zero Warnings & Zero Errors Enforcement)
echo "==> Cleaning old build artifacts and preparing fresh build directory..."
cleanup_build_artifacts
BUILD_DIR="$PROJECT_ROOT/build/DerivedData"
mkdir -p "$BUILD_DIR"
BUILD_LOG="$BUILD_DIR/xcodebuild.log"

SIGNING_KEY_FILE="${DINO_SIGNING_KEY:-$HOME/.dino/release-ed25519.key}"
PINNED_PUBLIC_KEY="${DINO_RELEASE_SIGNING_PUBLIC_KEY:-}"
if [ -z "$PINNED_PUBLIC_KEY" ] && [ -f "$SIGNING_KEY_FILE" ]; then
  PINNED_PUBLIC_KEY=$(node - "$SIGNING_KEY_FILE" <<'NODE'
const fs = require('fs');
const crypto = require('crypto');
const keyObj = crypto.createPrivateKey(fs.readFileSync(process.argv[2], 'utf8'));
const spki = crypto.createPublicKey(keyObj).export({ type: 'spki', format: 'der' });
process.stdout.write(spki.subarray(-32).toString('base64'));
NODE
)
fi

set +e
xcodebuild -project dino.xcodeproj \
  -scheme dino \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$BUILD_DIR" \
  MARKETING_VERSION="${NEW_VERSION}" \
  CURRENT_PROJECT_VERSION="${NEW_BUILD}" \
  DINO_RELEASE_SIGNING_PUBLIC_KEY="${PINNED_PUBLIC_KEY}" \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
  GCC_TREAT_WARNINGS_AS_ERRORS=YES \
  build > "$BUILD_LOG" 2>&1
BUILD_STATUS=$?
set -e

if [ "$BUILD_STATUS" -ne 0 ]; then
  echo "❌ Error: Compilation failed with exit code ${BUILD_STATUS}." >&2
  tail -n 25 "$BUILD_LOG" >&2
  exit 1
fi

# Strict check: reject release if any compiler/code warnings occurred
CODE_WARNINGS=$(grep -E "(:[0-9]+:[0-9]+: warning:)" "$BUILD_LOG" || true)
if [ -n "$CODE_WARNINGS" ]; then
  echo "❌ Error: Release build produced compiler warnings. Aborting release." >&2
  echo "$CODE_WARNINGS" >&2
  exit 1
fi
echo "==> Build succeeded cleanly (0 warnings, 0 errors)."

BUILT_APP="$BUILD_DIR/Build/Products/Release/Dino.app"

if [ ! -d "$BUILT_APP" ]; then
  echo "❌ Error: Compilation succeeded but build artifact not found at $BUILT_APP" >&2
  exit 1
fi

# 5. Staging, Metadata Cleanup, and Codesigning
echo "==> Staging and signing application bundle..."
STAGING_DIR="$PROJECT_ROOT/dist/staging"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"

cp -R "$BUILT_APP" "$STAGING_DIR/Dino.app"
cp "$STAGING_DIR/Dino.app/Contents/MacOS/Dino" "$STAGING_DIR/Dino.app/Contents/MacOS/dino" 2>/dev/null || true

# Strip quarantine and AppleDouble metadata
xattr -cr "$STAGING_DIR/Dino.app" 2>/dev/null || true

# Codesign nested worker helper then bundle with entitlements and verify code signature integrity
if [ -d "$STAGING_DIR/Dino.app/Contents/Helpers/DinoWorker.app" ]; then
  codesign --force --sign - --entitlements dino/dino.entitlements "$STAGING_DIR/Dino.app/Contents/Helpers/DinoWorker.app"
fi
codesign --force --deep --sign - --entitlements dino/dino.entitlements "$STAGING_DIR/Dino.app"
codesign --verify --deep --strict "$STAGING_DIR/Dino.app"
echo "==> Code signature verified successfully."

# 6. Archive Creation with ditto (immune to AppleDouble resource forks)
echo "==> Packaging archive with ditto..."
mkdir -p "$PROJECT_ROOT/dist"
ZIP_PATH="$PROJECT_ROOT/dist/Dino-${NEW_VERSION}.zip"
rm -f "$ZIP_PATH"

ditto -c -k --keepParent --norsrc "$STAGING_DIR/Dino.app" "$ZIP_PATH"

# 7. Compute SHA-256 Digest
SHA256=$(shasum -a 256 "$ZIP_PATH" | cut -d' ' -f1)
echo "==> Computed SHA-256: ${SHA256}"

# 8. Unregister and delete uncompressed build artifacts
# Prevents macOS LaunchServices and Spotlight from indexing duplicate Dino.app instances
echo "==> Unregistering intermediate build artifacts and deleting build directories..."
cleanup_build_artifacts

# 9. Update Checksums in Casks, Sync appcast.json & Pin SDK Checksum
echo "==> Updating checksum in packaging/homebrew/dino.rb and syncing tap..."
sed -i '' -E "s/sha256 .*/sha256 \"${SHA256}\"/g" packaging/homebrew/dino.rb
cp packaging/homebrew/dino.rb "$TAP_DIR/Casks/dino.rb"

# Strict verification: Valid Ruby syntax, no :no_check or legacy postflight, exact SHA-256
for cask_file in "packaging/homebrew/dino.rb" "$TAP_DIR/Casks/dino.rb"; do
  ruby -c "$cask_file" >/dev/null
  if grep -q ":no_check" "$cask_file"; then
    echo "❌ Security Error: ':no_check' found in $cask_file. Releases must have pinned cryptographic hashes." >&2
    exit 1
  fi
  if grep -qE '^\s*postflight\b' "$cask_file"; then
    echo "❌ DSL Error: Legacy 'postflight' found in $cask_file. Use 'postflight_steps' instead." >&2
    exit 1
  fi
  if ! grep -q "sha256 \"${SHA256}\"" "$cask_file"; then
    echo "❌ Security Error: Failed to update sha256 in $cask_file (expected ${SHA256})" >&2
    exit 1
  fi
done

echo "==> Pinning SHA-256 checksum in TypeScript SDK..."
node - "$NEW_VERSION" "$SHA256" <<'NODE'
const fs = require('fs');
const [ver, sha] = process.argv.slice(2);
const p = 'sdks/typescript/bin/dino.js';
let content = fs.readFileSync(p, 'utf8');
const match = content.match(/const RELEASE_CHECKSUMS = (\{[\s\S]*?\n\});/);
if (!match) {
  throw new Error('Could not locate RELEASE_CHECKSUMS block in ' + p);
}
const map = {};
for (const line of match[1].split('\n')) {
  const m = line.match(/^\s*'([^']+)'\s*:\s*'([a-f0-9]{64})'/);
  if (m) map[m[1]] = m[2];
}
map[ver] = sha;
const entries = Object.entries(map).map(([k, v]) => `  '${k}': '${v}'`).join(',\n');
const replacement = `const RELEASE_CHECKSUMS = {\n${entries}\n};`;
content = content.replace(match[0], replacement);
fs.writeFileSync(p, content);
NODE
node --check sdks/typescript/bin/dino.js

echo "==> Updating appcast.json for auto-updater..."
SIGNING_KEY_FILE="${DINO_SIGNING_KEY:-$HOME/.dino/release-ed25519.key}"
ED_SIG=""
if [ -f "$SIGNING_KEY_FILE" ]; then
  ED_SIG=$(node - "$NEW_VERSION" "$NEW_BUILD" "$SHA256" "https://github.com/tarunbtw/dino/releases/download/v${NEW_VERSION}/Dino-${NEW_VERSION}.zip" "$SIGNING_KEY_FILE" <<'NODE'
const fs = require('fs');
const crypto = require('crypto');
const [ver, build, sha, url, keyPath] = process.argv.slice(2);
const pem = fs.readFileSync(keyPath, 'utf8');
const keyObj = crypto.createPrivateKey(pem);
const msg = Buffer.from(`${ver}|${build}|${sha.toLowerCase()}|${url}`, 'utf8');
process.stdout.write(crypto.sign(null, msg, keyObj).toString('base64'));
NODE
)
fi

node - "$PROJECT_ROOT/appcast.json" "$NEW_VERSION" "$NEW_BUILD" "$SHA256" "$ED_SIG" <<'NODE'
const fs = require('fs');
const [outPath, ver, build, sha, sig] = process.argv.slice(2);
const doc = {
  version: ver,
  build: Number(build),
  url: `https://github.com/tarunbtw/dino/releases/download/v${ver}/Dino-${ver}.zip`,
  sha256: sha,
  notes: `Dino ${ver} release.`,
  minimumSystemVersion: '15.4'
};
if (sig) doc.ed25519Signature = sig;
fs.writeFileSync(outPath, JSON.stringify(doc, null, 2) + '\n');
NODE

# 10. Commit & Tag in Dino repository
echo "==> Committing release changes in dino repository..."
git add dino.xcodeproj/project.pbxproj dino/Services/DinoVersion.swift packaging/homebrew/dino.rb appcast.json sdks/typescript/package.json sdks/typescript/bin/dino.js sdks/python/pyproject.toml sdks/python/dino_browser/__init__.py
if git diff --cached --quiet; then
  echo "==> Working directory clean, no new changes to commit in dino."
else
  git commit -m "release: v${NEW_VERSION}"
  CREATED_RELEASE_COMMIT=true
fi

git tag -a "v${NEW_VERSION}" -m "Dino ${NEW_VERSION}"
CREATED_LOCAL_TAG=true

echo "==> Pushing main and tag v${NEW_VERSION} atomically to origin..."
git push --atomic origin main "refs/tags/v${NEW_VERSION}"
PUSHED_DINO=true

# 11. Create GitHub Release & Upload Asset via gh CLI
echo "==> Publishing release to GitHub via gh..."
if gh release view "v${NEW_VERSION}" >/dev/null 2>&1; then
  echo "==> Release v${NEW_VERSION} already exists on GitHub. Uploading archive..."
  gh release upload "v${NEW_VERSION}" "$ZIP_PATH" --clobber
else
  echo "==> Creating GitHub release v${NEW_VERSION}..."
  gh release create "v${NEW_VERSION}" "$ZIP_PATH" \
    --title "Dino ${NEW_VERSION}" \
    --generate-notes
fi

# 12. Commit & Push Homebrew Tap
echo "==> Committing and pushing Homebrew tap update..."
cd "$TAP_DIR"
git add Casks/dino.rb
git commit -m "dino: bump to ${NEW_VERSION}"
git push origin main
cd "$PROJECT_ROOT"

RELEASE_SUCCESS=true

# 13. Final Summary
echo ""
echo "=========================================================="
echo "🎉 Dino v${NEW_VERSION} successfully published and distributed!"
echo "=========================================================="
echo "  Archive:   ${ZIP_PATH}"
echo "  SHA-256:   ${SHA256}"
echo "  Release:   https://github.com/tarunbtw/dino/releases/tag/v${NEW_VERSION}"
echo "  Homebrew:  Pushed to tarunbtw/homebrew-tap (brew update && brew upgrade dino)"
echo "  SDKs:      Version updated to ${SDK_VERSION}."
echo ""
echo "👉 To publish the NPM and Python SDKs, run:"
echo "   ./scripts/sdks.sh"
echo "=========================================================="
echo ""
