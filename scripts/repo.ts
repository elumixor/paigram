/** The repository's own paths and the one file that says which version is being built. */
import { renameSync } from "node:fs";
import { $ } from "bun";

export const root = new URL("..", import.meta.url).pathname;
export const configPath = `${root}build-system/paigram.json`;
export const exampleConfigPath = `${root}build-system/paigram.example.json`;
/** Under `build-input/` with everything else a build writes: the box's file sync leaves that directory alone on the Mac. */
export const codesigningPath = `${root}build-input/paigram-codesigning`;
export const adHocCodesigningPath = `${root}build-input/paigram-codesigning-adhoc`;
export const secretsPath = `${root}submodules/PaiUI/Sources/PaiSecrets.swift`;
const versionsPath = `${root}versions.json`;

export interface Versions {
  /** versions.json also pins bazel, macos and the deploy Xcode; they are carried through untouched on a bump. */
  readonly [key: string]: string;
  readonly app: string;
  readonly xcode: string;
}

/**
 * Bazel defines that write the commit being built and its time into the app's Info.plist (`PaiBuildSha`, `PaiBuildAt`),
 * so the app can tell whether pai's newest build is another one. The commit's time, not the build's, keeps the cache.
 */
export async function buildStamp(): Promise<string> {
  const [sha, at] = (await $`git log -1 --format=%H%n%ct`.cwd(root).text()).trim().split("\n");
  return `--define=paiBuildSha=${sha} --define=paiBuildAt=${at}`;
}

export const readVersions = () => Bun.file(versionsPath).json() as Promise<Versions>;

/** Every release is a new patch (or minor) version recorded in versions.json and committed, so TestFlight tells builds apart. */
export async function bumpVersion(minor: boolean): Promise<string> {
  const versions = await readVersions();
  const [major, min, patch] = versions.app.split(".").map(Number);
  const app = minor ? `${major}.${min + 1}.0` : `${major}.${min}.${patch + 1}`;
  // A fresh file renamed over the old one: the old one may belong to another user (the box once left it so).
  await Bun.write(`${versionsPath}.tmp`, `${JSON.stringify({ ...versions, app }, null, 4)}\n`);
  renameSync(`${versionsPath}.tmp`, versionsPath);
  await $`git commit -qm ${`Paigram v${app}`} -- versions.json`.cwd(root);
  console.log(`version ${app}`);
  return app;
}
