// Build the SnowTale Swift/SpriteKit native view provider for macOS.
//
// The plugin is a standalone repository, so the C ABI header is vendored under
// abi/. Swift/ObjC class names are module-qualified: a content-derived module
// name gives each build its own class namespace, so a new generation can be
// loaded in-process by the host while the retired image stays resident.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
if (process.platform !== 'darwin') {
  throw new Error('SnowTale native provider requires macOS (swiftc + AppKit/SpriteKit)');
}

function xcrun(args) {
  const result = spawnSync('xcrun', args, { cwd: root, stdio: 'inherit' });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status ?? 1);
}

const libDir = path.join(root, 'lib');
mkdirSync(libDir, { recursive: true });
const library = path.join(libDir, 'macOS.dylib');

const arch = { arm64: 'arm64', x64: 'x86_64' }[process.arch];
if (!arch) throw new Error(`Unsupported Swift target: ${process.arch}`);

const native = path.join(root, 'native');
const header = path.join(root, 'abi', 'otools_native_view.h');
const sources = [
  'SnowPhysics.swift', 'SnowDockScenes.swift', 'SnowFestiveExtras.swift',
  'SnowBuddyCast.swift', 'SnowSettings.swift', 'SnowSettingsView.swift',
  'SnowMusic.swift', 'SnowImpactAudio.swift', 'SnowWindowOverlay.swift', 'SnowGifts.swift',
  'SnowInteractiveBalls.swift', 'SnowScene.swift', 'Plugin.swift',
].map((name) => {
  const full = path.join(native, name);
  if (!existsSync(full)) throw new Error(`Missing Swift source: ${full}`);
  return full;
});

const digest = createHash('sha256');
for (const file of [fileURLToPath(import.meta.url), header, ...sources]) {
  digest.update(file).update('\0').update(readFileSync(file));
}
const moduleName = `OToolsSnowTale_${digest.digest('hex').slice(0, 12)}`;

xcrun(['--sdk', 'macosx', 'swiftc', '-swift-version', '5', '-O', '-emit-library',
  '-module-name', moduleName, '-target', `${arch}-apple-macos13.0`,
  '-import-objc-header', header,
  '-framework', 'AppKit', '-framework', 'SpriteKit', '-framework', 'AVFoundation',
  '-Xlinker', '-install_name', '-Xlinker', '@rpath/otools-live-wallpaper.dylib',
  ...sources,
  '-o', library]);

console.log(`Built SnowTale native provider: ${library} (module ${moduleName})`);
