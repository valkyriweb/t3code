[Upstream v0.1.16](https://github.com/pingdotgg/t3code/releases/tag/v0.1.16) (`64fe9a63cd58b36bf61ef950796c1a2f7fcfcbff`) conflicts with fork main. **This draft is not a merge and must not be merged.**

Conflicting paths:

    .github/workflows/ci.yml
    apps/server/src/orchestration-v2/ProviderTurnStartService.test.ts
    apps/server/src/orchestration-v2/runtimeLayer.test.ts
    apps/server/src/os-jank.test.ts
    apps/server/src/preview/PortScanner.ts
    packages/shared/src/nodeSqliteClient.ts

To resolve locally, check out this branch, remove `.github/upstream-sync-conflict.md`, commit the removal, fetch the upstream tag, and merge it with `git merge --no-ff v0.1.16`. Resolve conflicts, test, push the resolution to this branch, update this description, and mark the PR ready for review. Use a **merge commit** to retain upstream ancestry. The workflow leaves maintainer commits alone.
