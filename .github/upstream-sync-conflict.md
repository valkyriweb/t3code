[Upstream v0.1.18](https://github.com/pingdotgg/t3code/releases/tag/v0.1.18) (`54edf6af83e72fefa86c2977afdd762b9075101c`) conflicts with fork main. **This draft is not a merge and must not be merged.**

Conflicting paths:

    .github/workflows/ci.yml
    .github/workflows/mobile-fingerprint-check.yml
    apps/desktop/src/app/DesktopEnvironment.ts
    apps/desktop/src/app/DesktopUserData.ts
    apps/server/src/orchestration-v2/ProviderTurnStartService.test.ts
    apps/server/src/orchestration-v2/runtimeLayer.test.ts
    apps/server/src/os-jank.test.ts
    apps/server/src/preview/PortScanner.test.ts
    apps/server/src/preview/PortScanner.ts
    apps/server/src/provider/userInputAttachments.test.ts
    apps/server/src/workspace/restoreMissingWorktree.ts
    packages/provider-pi/src/server/adapter.test.ts
    packages/provider-pi/src/server/adapter.ts
    packages/shared/package.json
    packages/shared/src/nodeSqliteClient.test.ts
    packages/shared/src/nodeSqliteClient.ts
    scripts/build-desktop-artifact.ts

To resolve locally, check out this branch, remove `.github/upstream-sync-conflict.md`, commit the removal, fetch the upstream tag, and merge it with `git merge --no-ff v0.1.18`. Resolve conflicts, test, push the resolution to this branch, update this description, and mark the PR ready for review. Use a **merge commit** to retain upstream ancestry. The workflow leaves maintainer commits alone.
