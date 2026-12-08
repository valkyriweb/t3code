export const FORK_DESKTOP_PRODUCT_NAME = "T3 Code (Fork)";
export const FORK_DESKTOP_BUNDLE_ID = "dev.valkyriweb.pi-desk";
export const FORK_DESKTOP_PROFILE = "pi-desk";

export function isForkDesktopExecutable(runtime: {
  readonly platform: NodeJS.Platform;
  readonly execPath: string;
  readonly electronVersion: string | undefined;
}): boolean {
  // The executable named in Info.plist survives renaming or moving the .app.
  return (
    runtime.platform === "darwin" &&
    runtime.electronVersion !== undefined &&
    runtime.execPath.endsWith(`/Contents/MacOS/${FORK_DESKTOP_PRODUCT_NAME}`)
  );
}
