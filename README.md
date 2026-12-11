# Corner Coffee: a software delivery demo

A tiny coffee shop page, and the pipeline that carries one change from a developer's branch to customers.

This is a training demo. It shows, end to end, how a new feature is built, deployed to a test environment, tested, and only then released.

## The story

```mermaid
flowchart LR
  pr[Pull request] --> build[Build an image]
  build --> dev[Deploy to dev]
  dev --> gate{Testkube gate}
  gate -- fails --> blocked[Merge is blocked]
  blocked -- fix and push --> build
  gate -- passes --> merge[Merge]
  merge --> prod[Same image goes to prod]
```

1. A developer opens a pull request with a change.
2. GitHub Actions packages the change as a container image.
3. Argo CD deploys that image to **dev**.
4. Testkube tests dev in a real browser. This is the gate.
5. If the gate fails, the pull request cannot be merged. If it passes, it can.
6. On merge, the same image is released to **prod**. Nothing is built again.

Every page says where it runs and what it runs. A big banner shows PROD or DEV. Under it are the version, the commit, the change and who made it. The change is the last change to the shop itself, so a commit that only touches the docs or the pipeline does not show up there. The page reloads on its own when a new build arrives.

## Demo commands

The demo runs from the terminal with [Just](https://just.systems). Install the tools once with `brew bundle`.

```sh
just                        # the plan, step by step
just doctor                 # before the call: checks everything, changes nothing
just start delivery         # the whole demo, with a pause before each step
just start delivery auto    # the same, straight through (the end-to-end test)
just watch                  # the pods of dev, prod and the test runs, live
just reset                  # after the call: closes the demo pull request, puts dev and prod back
```

One step at a time (`just menu` picks them from a list):

| Step | Command | What to show |
|---|---|---|
| A developer opens the pull request | `just open` | The pull request. The build starts. |
| GitHub builds it, dev runs it | `just dev` | Dev: the new card, and no Order now button |
| The gate | `just gate` | The Testkube run, then the red check and the grey Merge button |
| The fix | `just fix`, then `just dev` and `just gate` | The pipeline runs again. The check turns green. |
| Merge | `just merge` | You click Merge on GitHub |
| Release | `just prod` | Prod: the same image that passed the gate |

The values for your own cluster (the kubectl context, the addresses of dev and prod) are at the top of the `justfile`. A full run merges today's special into main. `just reset` takes it out again with a pull request that passes the gate, so the next run starts from the same place.

## What is in this repository

| Path | What it holds |
|---|---|
| `app/` | The shop. One small Node.js server with no dependencies. |
| `Dockerfile` | How the shop is packaged as a container image. |
| `justfile`, `scripts/demo-lib.sh`, `Brewfile` | The demo commands (see Demo commands). |
| `.github/workflows/pr.yml` | Runs on every pull request. Builds the image, sends it to dev, then runs the Testkube gate. |
| `.github/workflows/promote.yml` | Runs on merge. Releases the tested image to prod. |
| `.github/workflows/baseline.yml` | Puts dev and prod back to the starting point of the demo. |
| `deploy/base/` | What runs in Kubernetes: one Deployment and one Service. |
| `deploy/overlays/dev`, `deploy/overlays/prod` | The two environments. Same shop, different namespace, image tag and port. |
| `deploy/argocd/applications.yaml` | Tells Argo CD what to keep running: dev, prod, and the helper that watches the registry. The only file applied to the cluster by hand. |
| `deploy/argocd/image-updater/` | Installs Argo CD Image Updater and tells it which image tag each environment follows. |
| `docs/cluster-setup.md` | The log of one real setup, with where each value comes from. |
| `testkube/shop-e2e.yaml` | The gate: a Testkube Test Workflow that runs the browser test inside the cluster. |
| `tests/e2e/` | The browser test (Playwright). It loads the page and places an order. |
| `demo/patches/` | The two changes used in the demo. |

## How an image reaches an environment

Each environment follows one image tag that moves.

| Tag | Moves | Meaning |
|---|---|---|
| `pr-<number>-<commit>` | never | The image built for one commit of one pull request. |
| `dev` | yes | What dev runs. Every pull request build points it at its new image. |
| `prod-<commit>` | never | A record of what was released. |
| `prod` | yes | What prod runs. A merge points it at the image that passed the gate. |
| `base-<commit>` | never | The starting point of the demo. |

Argo CD Image Updater watches the `dev` and `prod` tags. When a tag points at a different image, Argo CD rolls that image out.

Releasing does not build. It adds the `prod` tag to the image that was tested in dev. The promote workflow compares the two fingerprints (digests) and fails if they differ.

## Run the shop on your own machine

```sh
ENVIRONMENT=dev node app/server.js
# then open http://localhost:8080
```

Run the browser test against it:

```sh
cd tests/e2e
npm ci
npx playwright install chromium
npx playwright test
```

## The two demo changes

`demo/patches/01-todays-special.patch` adds a "Today's special" card to the page. It also hides the Order now button by mistake, so the gate fails.

`demo/patches/02-show-order-button.patch` shows the button again, so the gate passes.

By hand, the demo is:

```sh
git switch -c demo/todays-special
git apply demo/patches/01-todays-special.patch
git commit -am "Add today's special to the menu"
git push -u origin demo/todays-special
gh pr create --fill          # dev updates, the gate fails, merge is blocked

git apply demo/patches/02-show-order-button.patch
git commit -am "Show the Order now button again"
git push                     # dev updates, the gate passes

gh pr merge --merge          # prod gets the same image
```

## Set up

The cluster needs two things first: Argo CD, and a Testkube runner.

Then apply one file:

```sh
kubectl apply -f deploy/argocd/applications.yaml
```

Argo CD reads the rest from this repository. It starts dev and prod. It also installs Argo CD Image Updater (v1.5.1), set to look at the registry every 10 seconds.

Open the two environments in a browser on any node of the cluster: prod on port `30080`, dev on port `30081`. The ports are set in the two overlays.

Create the test in Testkube:

```sh
testkube create testworkflow -f testkube/shop-e2e.yaml --update
```

`docs/cluster-setup.md` is the log of one real setup, step by step, with where each value comes from.

In this repository, under Settings, Secrets and variables, Actions:

| Kind | Name | Value |
|---|---|---|
| Variable | `TESTKUBE_ORG` | The Testkube organization id |
| Variable | `TESTKUBE_ENV` | The Testkube environment id |
| Variable | `DEMO_RUNNER` | The name of the Testkube runner in the cluster where dev lives |
| Secret | `TESTKUBE_API_TOKEN_GITHUB` | A Testkube API token, for GitHub to use |

Protect the `main` branch and require the status check `testkube-gate`.

Mark the starting point once: `git push origin main:demo-baseline`. That makes a branch named `demo-baseline`, builds the first image and points `prod` and `dev` at it. Nobody works on that branch. It only marks where the demo begins.

## If you move this repository

The workflows take the repository name from GitHub. These files name it directly and need a change:

- `deploy/base/deployment.yaml`, `deploy/overlays/dev/kustomization.yaml`, `deploy/overlays/prod/kustomization.yaml` (the image)
- `deploy/argocd/applications.yaml` (the repository Argo CD reads)
- `deploy/argocd/image-updater/shop.yaml` (the image tags to follow)
- `testkube/shop-e2e.yaml` (where the test is fetched from)
