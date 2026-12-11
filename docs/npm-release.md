<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (C) 2026 bit contributors -->

# npm release

The [npm workflow](../.github/workflows/npm-publish.yml) builds and tests
`@mizchi/bit` with its JavaScript and WASI commands. The publish job uses
the tarball produced by the build job.

## Register GitHub Actions with npm

Once `npm-publish.yml` is on the default branch of `bit-vcs/bit`, open
the package settings on npmjs.com and select **Trusted publishing**.

| Field | Value |
| --- | --- |
| Provider | GitHub Actions |
| Organization or user | `bit-vcs` |
| Repository | `bit` |
| Workflow filename | `npm-publish.yml` |
| Environment | Leave blank |
| Allowed action | `npm publish` |

The same registration can be made with npm CLI 11.15 or later.

```sh
npm login --registry https://registry.npmjs.org/
npm trust github @mizchi/bit --repo bit-vcs/bit --file npm-publish.yml --allow-publish
```

Register close to the first release. npm requires a successful first
publish within two days of creating the trust relationship.
[npm Trusted Publishing](https://docs.npmjs.com/trusted-publishers/)

## Run the workflow

Dispatch the workflow on `main` to build, test, and save the npm tarball.
Set `publish=true` when the version in `npm/package.json` is ready to
publish to the public npm registry.

```sh
gh workflow run npm-publish.yml --ref main
gh workflow run npm-publish.yml --ref main -f publish=true
```
