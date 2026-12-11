#!/usr/bin/env node
// Installs the skills in this package into a project's (or the user's) skills directory.
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const skillName = 'host-container-capabilities';
const skillsRoot = join(packageRoot, 'skills');
const skillSource = join(skillsRoot, skillName);
const skillNames = readdirSync(skillsRoot, { withFileTypes: true })
    .filter((entry) => entry.isDirectory() && existsSync(join(skillsRoot, entry.name, 'SKILL.md')))
    .map((entry) => entry.name);

const usage = `Usage: ${skillName} <command> [options]

Commands:
  install          Copy the skills (${skillNames.join(', ')}) into .claude/skills in the current directory
  path             Print the directory of the ${skillName} skill inside this package
  version          Print the package version

Options for install:
  --global         Install into ~/.claude/skills instead of the current directory
  --dir <path>     Install into <path>/<skill> instead (for other agents' skills directories)
  --skill <name>   Install only this skill (repeatable). Default: all of them
  --force          Replace existing copies
`;

function fail(message) {
    process.stderr.write(`${skillName}: ${message}\n`);
    process.exit(1);
}

function install(args) {
    let target = join(process.cwd(), '.claude', 'skills');
    let force = false;
    const selected = [];
    for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg === '--global') {
            target = join(homedir(), '.claude', 'skills');
        } else if (arg === '--dir') {
            const dir = args[++i];
            if (!dir) fail('--dir needs a path');
            target = resolve(dir);
        } else if (arg === '--force') {
            force = true;
        } else if (arg === '--skill') {
            const name = args[++i];
            if (!name) fail('--skill needs a skill name');
            if (!skillNames.includes(name)) fail(`unknown skill '${name}'. Skills: ${skillNames.join(', ')}`);
            selected.push(name);
        } else {
            fail(`unknown option '${arg}'`);
        }
    }
    const destinations = (selected.length ? selected : skillNames).map((name) => [name, join(target, name)]);
    const existing = destinations.filter(([, destination]) => existsSync(destination));
    if (existing.length && !force) {
        fail(`${existing.map(([, destination]) => destination).join(', ')} already exists. Pass --force to replace it.`);
    }
    mkdirSync(target, { recursive: true });
    for (const [name, destination] of destinations) {
        if (existsSync(destination)) rmSync(destination, { recursive: true });
        cpSync(join(skillsRoot, name), destination, { recursive: true });
        process.stdout.write(`Installed ${name} to ${destination}\n`);
    }
}

const [command, ...rest] = process.argv.slice(2);
switch (command) {
    case 'install':
        install(rest);
        break;
    case 'path':
        process.stdout.write(`${skillSource}\n`);
        break;
    case 'version':
    case '--version':
    case '-v':
        process.stdout.write(`${JSON.parse(readFileSync(join(packageRoot, 'package.json'), 'utf8')).version}\n`);
        break;
    case undefined:
    case 'help':
    case '--help':
    case '-h':
        process.stdout.write(usage);
        break;
    default:
        process.stderr.write(usage);
        fail(`unknown command '${command}'`);
}
