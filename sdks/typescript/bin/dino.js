#!/usr/bin/env node

/**
 * Dino Browser CLI Wrapper
 * Resolves local Dino.app installation, global binary, ~/.dino/bin/dino,
 * or auto-downloads the native macOS engine from GitHub Releases.
 */

const { spawn, execSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

const DINO_VERSION = '0.77';
const GITHUB_REPO = 'tarunbtw/dino';

// Known release archive SHA-256 checksums to guard against unverified execution (CWE-494)
const RELEASE_CHECKSUMS = {
  '0.67': 'de54e53ddb226643f67b18cc66cb1b26e7621992ac721d5c4c19fefe1b328782',
  '0.66': 'ba1c860a4cd1280b47fb2bd73b05280b6cb966c2df054bd399f04ab905272591',
  '0.68': '29b1da03fdf03840485ddfff229c085b7d2b1937127135bc2017952c293792af',
  '0.69': '01ec44a7a0e71baae064d3a9fe27ec3f50640283e3eff6ee1b678e687683f717',
  '0.70': '57c37c0e128bfa0a6b5bf2e351d037e716a2ce0ca88193bb3995d4d24d4dbaa5',
  '0.71': 'dd8f12c7bddae6e64bb721e0e95563198a9125bf673353c13417d62d2d3fbf21',
  '0.72': '9c388cc1a8297e4de81155f93708b90745596478b691d409626e36b6b16e839f',
  '0.73': 'd9533c302c1798924d8a7cb19c92b68527a83ff12af4742051d3a9317e08c26e',
  '0.74': 'b1125eb7f0a4b12ac35290aa01a4df12adf84e5f4d4924e5ce3c97d775e1a422',
  '0.75': '1c6b9834d5e5da5b9daf1025ae9504992048ac38cc1219e806a8b65a2f18aeab',
  '0.76': 'a8084495bd1a591008ce633b8c7642520be782460183029cac4acd9097085723',
  '0.77': 'b43dd70c043002a84a6cb5c23dde6e7d43f83c5e289c7dddb248ab1e838bb458'
};

function verifyChecksum(filePath, expectedSha256) {
  const fileBuffer = fs.readFileSync(filePath);
  const hash = crypto.createHash('sha256').update(fileBuffer).digest('hex');
  if (hash.toLowerCase() !== expectedSha256.toLowerCase()) {
    throw new Error(`Checksum mismatch! Expected SHA-256: ${expectedSha256}, got: ${hash}`);
  }
}

function downloadBinary(targetPath) {
  if (os.platform() !== 'darwin') {
    console.error('\x1b[31m[dino]\x1b[0m Dino is an ultra-light native macOS WebKit browser engine and requires macOS.');
    process.exit(1);
  }

  const url = `https://github.com/${GITHUB_REPO}/releases/download/v${DINO_VERSION}/Dino-${DINO_VERSION}.zip`;
  console.log(`\x1b[36m[dino]\x1b[0m Downloading native macOS engine (v${DINO_VERSION})...`);

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'dino-download-'));
  const zipPath = path.join(tmpDir, `Dino-${DINO_VERSION}.zip`);
  const extractDir = path.join(tmpDir, 'extracted');

  try {
    execSync(`curl -fsSL "${url}" -o "${zipPath}"`, { stdio: 'inherit' });

    const expectedHash = RELEASE_CHECKSUMS[DINO_VERSION];
    if (!expectedHash) {
      if (process.env.DINO_ALLOW_UNVERIFIED !== '1') {
        throw new Error(`No SHA-256 checksum pinned for version ${DINO_VERSION}. Refusing unverified binary download.`);
      }
      console.warn(`\x1b[33m[dino]\x1b[0m Warning: DINO_ALLOW_UNVERIFIED=1 set; skipping checksum verification for v${DINO_VERSION}.`);
    } else {
      console.log(`\x1b[36m[dino]\x1b[0m Verifying SHA-256 checksum...`);
      verifyChecksum(zipPath, expectedHash);
      console.log(`\x1b[32m[dino]\x1b[0m Checksum verified successfully.`);
    }

    fs.mkdirSync(extractDir, { recursive: true });
    execSync(`ditto -x -k "${zipPath}" "${extractDir}"`, { stdio: 'ignore' });

    const extractedApp = path.join(extractDir, 'Dino.app');
    let binaryName = 'Dino';
    if (!fs.existsSync(path.join(extractedApp, 'Contents', 'MacOS', binaryName))) {
      binaryName = 'dino';
    }
    if (!fs.existsSync(path.join(extractedApp, 'Contents', 'MacOS', binaryName))) {
      throw new Error('Dino binary not found inside release archive.');
    }

    const installedApp = path.join(dinoDir, 'Dino.app');
    if (fs.existsSync(installedApp)) {
      fs.rmSync(installedApp, { recursive: true, force: true });
    }
    execSync(`ditto "${extractedApp}" "${installedApp}"`, { stdio: 'ignore' });
    const appBinary = path.join(installedApp, 'Contents', 'MacOS', binaryName);
    fs.chmodSync(appBinary, 0o755);

    fs.mkdirSync(path.dirname(targetPath), { recursive: true, mode: 0o755 });
    try { fs.unlinkSync(targetPath); } catch {}
    fs.symlinkSync(appBinary, targetPath);
    console.log(`\x1b[32m[dino]\x1b[0m Native engine installed successfully to ${installedApp} (linked at ${targetPath})`);
    return targetPath;
  } catch (err) {
    console.error(`\x1b[31m[dino]\x1b[0m Failed to download binary: ${err.message}`);
    process.exit(1);
  } finally {
    try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch {}
  }
}

function resolveBinary(autoDownload = true) {
  // 1. Check custom environment variable
  if (process.env.DINO_BIN && fs.existsSync(process.env.DINO_BIN)) {
    return process.env.DINO_BIN;
  }

  // 2. Check /Applications/Dino.app
  const appBins = [
    '/Applications/Dino.app/Contents/MacOS/dino',
    '/Applications/Dino.app/Contents/MacOS/Dino'
  ];
  for (const appPath of appBins) {
    if (fs.existsSync(appPath)) {
      return appPath;
    }
  }

  // 3. Check ~/.dino/bin/dino
  const userBin = path.join(os.homedir(), '.dino', 'bin', 'dino');
  if (fs.existsSync(userBin)) {
    return userBin;
  }

  // 4. Check PATH via 'which dino'
  try {
    const p = execSync('which dino 2>/dev/null', { encoding: 'utf8' }).trim();
    if (p && fs.existsSync(p)) {
      return p;
    }
  } catch {}

  // 5. Tier 3: Auto-download fallback
  if (autoDownload) {
    return downloadBinary(userBin);
  }

  return null;
}

const args = process.argv.slice(2);

// Explicit install trigger: "npx dino install"
if (args[0] === 'install') {
  const userBin = path.join(os.homedir(), '.dino', 'bin', 'dino');
  downloadBinary(userBin);
  process.exit(0);
}

const binary = resolveBinary(true);

const child = spawn(binary, args, {
  stdio: 'inherit',
  env: process.env
});

child.on('exit', (code, signal) => {
  if (signal) {
    process.kill(process.pid, signal);
  } else {
    process.exit(code ?? 0);
  }
});
