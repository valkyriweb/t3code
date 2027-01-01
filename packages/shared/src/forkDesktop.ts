// oxlint-disable-next-line effecttsgo/node-builtin-import -- Identify the running Electron bundle during startup.
import * as NodeFS from "node:fs";
// oxlint-disable-next-line effecttsgo/node-builtin-import -- The bundle probe is synchronous at startup.
import * as NodePath from "node:path";

export const FORK_DESKTOP_PRODUCT_NAME = "T3 Code (Fork)";
export const FORK_DESKTOP_BUNDLE_ID = "dev.valkyriweb.pi-desk";
export const FORK_DESKTOP_PROFILE = "pi-desk";

export function isForkDesktopExecutable(runtime: {
  readonly platform: NodeJS.Platform;
  readonly execPath: string;
  readonly electronVersion: string | undefined;
}): boolean {
  if (runtime.platform !== "darwin" || runtime.electronVersion === undefined) return false;

  let executable = runtime.execPath;
  try {
    executable = NodeFS.realpathSync(executable);
  } catch {
    // The bundle can still be identified via the original path if realpath failed.
  }
  const macOS = NodePath.dirname(executable);
  const contents = NodePath.dirname(macOS);
  if (
    NodePath.basename(macOS).toLowerCase() !== "macos" ||
    NodePath.basename(contents).toLowerCase() !== "contents"
  ) {
    return false;
  }
  try {
    // electron-builder writes an XML plist; its bundle ID survives renaming the app or binary.
    const plist = NodeFS.readFileSync(NodePath.join(contents, "Info.plist"), "utf8");
    return (
      /<key>\s*CFBundleIdentifier\s*<\/key>\s*<string>\s*([^<]+?)\s*<\/string>/.exec(plist)?.[1] ===
      FORK_DESKTOP_BUNDLE_ID
    );
  } catch {
    return false;
  }
}
