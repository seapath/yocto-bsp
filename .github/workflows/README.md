<!-- DON'T move this file up in .github otherwise it will be shown in the repository front page. -->

# CI/CD documentation

In order to centralize the CI on this repository, the CI on meta-seapath is redirected here via `workflow_dispatch` actions.

## Diagram

The red stroked boxes are the workflows that can potentially run in the context of an external contributor's PR. Those workflows are ran unprivileged: no secrets, read-only token (see https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflows-in-forked-repositories).

Since we sometimes need secrets (e.g. to dispatch workflows) we circumvent this issue by chaining them to privileged workflows using `workflow_run` trigger. We need to be extra careful not to leak secrets in workflows that execute potential unsafe user code, thus **only the specific permissions should explicitely be set**.

```mermaid
flowchart TD
    classDef unprivileged stroke:red,stroke-dasharray:5;

   subgraph yocto-bsp
        push-bsp[push.yml]
        pr-bsp[pr.yml]:::unprivileged

        pr-summary.yml
        periodic-cve-check.yml
        _cve-check.yml
        _build.yml
        build-and-s3-upload.yml
        release-env([release environment])

        build-and-s3-upload.yml -.->|reads secrets| release-env

        pr-bsp ==> _build.yml
        pr-bsp ==> _cve-check.yml
        pr-bsp -.->|workflow_run| pr-summary.yml

        periodic-cve-check.yml ==> _cve-check.yml

        push-bsp ==> _build.yml
        push-bsp -.->|workflow_run| periodic-cve-check.yml

   end

   subgraph meta-seapath
        push-meta[push.yml] -->|workflow_dispatch| push-bsp

        pr-meta[pr.yml]:::unprivileged
        pr-deleg-meta[pr-delegation.yml]

        pr-meta -.->|workflow_run| pr-deleg-meta
        pr-deleg-meta -->|workflow_dispatch| pr-bsp
   end
```

## Release builds

`build-and-s3-upload.yml` is a `workflow_dispatch` workflow. The release orchestration in seapath/.github ([`build-release.yml`](https://github.com/seapath/.github/blob/main/.github/workflows/build-release.yml)) dispatches it, and it can also be started by hand. It builds the release images, signs the update packages with the production SWUpdate key, verifies the signatures and uploads the files to S3.

Its job runs in the `release` GitHub Environment, which holds the signing secrets, and waits for a reviewer to approve the deployment. Maintainers will find the secrets and the environment setup on the [Maintainers wiki page](https://lf-energy.atlassian.net/wiki/spaces/SEAP/pages/31821931/Maintainers).
