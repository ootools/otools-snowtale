// Build the SnowTale native view provider for Windows (Rust cdylib).
// The macOS Swift provider is built by build-native.mjs; this script produces
// lib/Windows.dll with the same C ABI v1 exports.
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const manifest = path.join(root, 'native-windows', 'Cargo.toml');
const metadata = spawnSync('cargo', ['metadata', '--manifest-path', manifest, '--no-deps', '--format-version', '1'], {
  cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'],
});
if (metadata.error) throw metadata.error;
if (metadata.status !== 0) process.exit(metadata.status ?? 1);
const targetDir = JSON.parse(metadata.stdout).target_directory;

const build = spawnSync('cargo', ['build', '--release', '--manifest-path', manifest], {
  cwd: root, stdio: 'inherit',
});
if (build.error) throw build.error;
if (build.status !== 0) process.exit(build.status ?? 1);

const built = path.join(targetDir, 'release', 'otools_snowtale_windows.dll');
if (!existsSync(built)) throw new Error(`Missing native artifact: ${built}`);
const libDir = path.join(root, 'lib');
mkdirSync(libDir, { recursive: true });
const output = path.join(libDir, 'Windows.dll');
copyFileSync(built, output);
console.log(`Built SnowTale Windows provider: ${output}`);