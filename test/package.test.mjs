import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const name = 'host-container-capabilities';
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
const skill = readFileSync(join(root, 'skills', name, 'SKILL.md'), 'utf8');
const bin = join(root, 'bin', `${name}.mjs`);
const skillNames = ['host-container-capabilities', 'host-container-cleanup'];

test('the skill is named after its directory, and the package after the skill, in the kothar-hq scope', () => {
    assert.match(skill, /^---\r?\nname: host-container-capabilities\r?\n/);
    assert.equal(pkg.name, `@kothar-hq/${name}`);
});

test('the skills, the package and the changelog agree on the version', () => {
    for (const other of skillNames) {
        const text = readFileSync(join(root, 'skills', other, 'SKILL.md'), 'utf8');
        assert.match(text, new RegExp(`^---\\r?\\nname: ${other}\\r?\\n`), `${other}/SKILL.md is named after its directory`);
        assert.equal(text.match(/^ {2}version: "([^"]+)"$/m)?.[1], pkg.version, `${other}/SKILL.md version`);
    }
test('the skill has the frontmatter the skills CLI requires: a name and a description', () => {
    assert.match(skill, /^description: \S/m);
});

test('the repo-only skills are hidden from the skills CLI', () => {
    const dev = readFileSync(join(root, '.claude', 'skills', 'bump-version', 'SKILL.md'), 'utf8');
    assert.match(dev, /^metadata:\r?\n {2}internal: true\r?$/m);
});

test('the skill, the package and the changelog agree on the version', () => {
    const skillVersion = skill.match(/^ {2}version: "([^"]+)"$/m)?.[1];
    assert.equal(skillVersion, pkg.version);
    const changelog = readFileSync(join(root, 'CHANGELOG.md'), 'utf8');
    assert.ok(changelog.includes(`## ${pkg.version}`), `CHANGELOG.md has no "## ${pkg.version}" section`);
});

test('the package ships both skills, their scripts and the installer', () => {
    for (const file of ['SKILL.md', 'scripts/Get-HostCapabilities.ps1', 'scripts/host-capabilities.sh']) {
        assert.ok(existsSync(join(root, 'skills', name, file)), file);
    }
    for (const file of ['SKILL.md', 'scripts/Invoke-HostContainerCleanup.ps1']) {
        assert.ok(existsSync(join(root, 'skills', 'host-container-cleanup', file)), file);
    }
    assert.deepEqual(pkg.files, ['bin', 'skills']);
    assert.equal(pkg.bin[name], `bin/${name}.mjs`);
});

test('install copies the skill, and refuses to overwrite without --force', () => {
    const dir = mkdtempSync(join(tmpdir(), 'hcc-install-'));
    try {
        execFileSync(process.execPath, [bin, 'install'], { cwd: dir });
        const installed = join(dir, '.claude', 'skills', name);
        assert.equal(readFileSync(join(installed, 'SKILL.md'), 'utf8'), skill);
        assert.ok(existsSync(join(installed, 'scripts', 'host-capabilities.sh')));
        assert.ok(existsSync(join(dir, '.claude', 'skills', 'host-container-cleanup', 'scripts', 'Invoke-HostContainerCleanup.ps1')));

        const again = spawnSync(process.execPath, [bin, 'install'], { cwd: dir, encoding: 'utf8' });
        assert.equal(again.status, 1);
        assert.match(again.stderr, /already exists/);

        execFileSync(process.execPath, [bin, 'install', '--force'], { cwd: dir });
        execFileSync(process.execPath, [bin, 'install', '--dir', join(dir, 'other')], { cwd: dir });
        assert.ok(existsSync(join(dir, 'other', name, 'SKILL.md')));
    } finally {
        rmSync(dir, { recursive: true, force: true });
    }
});

test('install --skill installs only the named skill, and rejects an unknown one', () => {
    const dir = mkdtempSync(join(tmpdir(), 'hcc-install-'));
    try {
        execFileSync(process.execPath, [bin, 'install', '--skill', 'host-container-cleanup'], { cwd: dir });
        assert.ok(existsSync(join(dir, '.claude', 'skills', 'host-container-cleanup', 'SKILL.md')));
        assert.ok(!existsSync(join(dir, '.claude', 'skills', name)));

        const unknown = spawnSync(process.execPath, [bin, 'install', '--skill', 'nope'], { cwd: dir, encoding: 'utf8' });
        assert.equal(unknown.status, 1);
        assert.match(unknown.stderr, /unknown skill 'nope'/);
    } finally {
        rmSync(dir, { recursive: true, force: true });
    }
});

test('the repo-internal bump-version skill is hidden from the skills CLI', () => {
    const text = readFileSync(join(root, '.claude', 'skills', 'bump-version', 'SKILL.md'), 'utf8');
    assert.match(text.split(/^---\r?$/m)[1], /^metadata:\r?\n {2}internal: true\r?$/m);
});

test('version prints the package version, and an unknown command fails', () => {
    assert.equal(execFileSync(process.execPath, [bin, 'version'], { encoding: 'utf8' }).trim(), pkg.version);
    assert.equal(spawnSync(process.execPath, [bin, 'nonsense']).status, 1);
});
