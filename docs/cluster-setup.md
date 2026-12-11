# Cluster setup: the log of one real run

This is what it took to bring the demo up on one cluster, in order.
Each step says what was run, what happened, and where each value comes from.

It was done on December 10, 2026, on a single-node Kubernetes cluster (k3s).

## What was there before

| Thing | Where | How to check |
|---|---|---|
| Argo CD 3.4 | namespace `argocd` | `kubectl -n argocd get deploy` |
| A Testkube runner named `testkube-runner` | namespace `testkube` | `kubectl -n testkube get pods` |

Nothing of the demo existed yet. No `shop-dev`, no `shop-prod`, no Image Updater.

## The whole setup in one picture

```mermaid
flowchart LR
  apply[kubectl apply<br/>one file] --> apps[Three Argo CD<br/>applications]
  apps --> read[Argo CD reads<br/>this repository]
  read --> run[Dev and prod<br/>are running]
  read --> helper[Image Updater<br/>is installed]
  helper --> watch[It watches the<br/>dev and prod tags]
```

One file is applied by hand. Argo CD does the rest from the repository.

## Step 1. Put the code on GitHub and mark the starting point

```sh
git push -u origin main
git push origin main:demo-baseline
```

The second command makes a branch named `demo-baseline`. Nobody works on it. It marks where the demo begins.

Pushing that branch started the **Baseline** workflow (`.github/workflows/baseline.yml`). It took about 40 seconds. It did two things:

1. It built the first image and named it `base-<commit>`.
2. It pointed the `prod` tag and the `dev` tag at that image.

No setting was needed for the image to be readable. The cluster pulled it without a password, so the image was public from the first build.

## Step 2. Tell Argo CD about the demo

This is the only change made to the cluster by hand:

```sh
kubectl apply -f deploy/argocd/applications.yaml
```

In this run the file was applied through a Kubernetes MCP server. That does the same as the command above.

It created three Argo CD applications. About 40 seconds later all three were `Synced` and `Healthy`.

| Application | Reads this folder | What Argo CD created |
|---|---|---|
| `shop-dev` | `deploy/overlays/dev` | namespace `shop-dev`, Deployment `shop`, Service `shop` |
| `shop-prod` | `deploy/overlays/prod` | namespace `shop-prod`, Deployment `shop`, Service `shop` |
| `image-updater` | `deploy/argocd/image-updater` | Argo CD Image Updater 1.5.1 in namespace `argocd`, and the object that tells it which tags to follow |

Then Image Updater looked at the registry for the first time. Its log said, for each environment:

```
Setting new image to ghcr.io/<owner>/delivery-demo:dev@sha256:<fingerprint>
Successfully updated application spec for shop-dev
```

That line is the heart of the demo. Image Updater saw which image the `dev` tag points at, and wrote that exact image into the `shop-dev` application. Argo CD then rolled it out. From then on it looks again every 10 seconds.

## Step 3. Create the test in Testkube

```sh
testkube create testworkflow -f testkube/shop-e2e.yaml --update
testkube run testworkflow shop-e2e --target name=testkube-runner
```

In this run both were done through the Testkube MCP server, from the same file. The commands above do the same.

The first run passed in about 55 seconds, on the runner inside the cluster.

## Step 4. Settings in GitHub

Under Settings, Secrets and variables, Actions:

| Kind | Name | Where the value comes from |
|---|---|---|
| Variable | `TESTKUBE_ORG` | The Testkube dashboard address: the part after `/organization/` |
| Variable | `TESTKUBE_ENV` | The same address: the part after `/environment/` |
| Variable | `DEMO_RUNNER` | The runner's name in Testkube. Here it is `testkube-runner` |
| Secret | `TESTKUBE_API_TOKEN_GITHUB` | A Testkube API token, made in Testkube under Organization Management, API Tokens. A member token with Run on the environment is enough |

Under Settings, Branches: protect `main` and require the status check `testkube-gate`.

## Check it yourself

```sh
# The three applications
kubectl -n argocd get applications

# What dev runs right now
kubectl -n shop-dev get deploy,svc,pods
kubectl -n shop-dev get deploy shop -o jsonpath='{.spec.template.spec.containers[0].image}'

# The image Image Updater wrote into the application
kubectl -n argocd get application shop-dev -o jsonpath='{.spec.source.kustomize.images}'

# What Image Updater did last
kubectl -n argocd logs deploy/argocd-image-updater-controller --tail=20

# How often it looks at the registry
kubectl -n argocd get configmap argocd-image-updater-config -o jsonpath='{.data.interval}'

# The port a browser uses for dev
kubectl -n shop-dev get svc shop -o jsonpath='{.spec.ports[0].nodePort}'

# What the page itself says it runs
curl http://<a node of the cluster>:30081/version
```

Open prod at `http://<a node of the cluster>:30080` and dev at `http://<a node of the cluster>:30081`.
Both are plain HTTP. A browser that is set to always use secure connections asks before it opens them.

## Where each value comes from

Read a row from left to right: the value, the file that sets it, and what depends on it.

| Value | Set in | Used by |
|---|---|---|
| Image name `ghcr.io/<owner>/delivery-demo` | The workflows build it as `ghcr.io/` plus the repository's owner and name, in lower case | `deploy/base/deployment.yaml` (`image:`), both overlays (`images.name`), `deploy/argocd/image-updater/shop.yaml` (`imageName`) |
| Tag `dev` | `pr.yml`, in the build step (`tags:`) | `deploy/overlays/dev` (`newTag: dev`) and `shop.yaml` |
| Tag `prod` | `promote.yml` adds it to the tested image | `deploy/overlays/prod` (`newTag: prod`) and `shop.yaml` |
| Namespaces `shop-dev`, `shop-prod` | Each overlay (`namespace:`) and each application (`destination.namespace`) | `CreateNamespace=true` in the application makes Argo CD create them |
| Application names `shop-dev`, `shop-prod` | `applications.yaml` (`metadata.name`) | `shop.yaml` (`namePattern`). The two must match, or Image Updater updates nothing |
| Label `app: shop` | `deploy/base/deployment.yaml`, on the pod | `deploy/base/service.yaml` (`selector`). This is how the Service finds the pod |
| Port `8080` | `app/server.js` listens on it. The Deployment names it `http` | The Service sends its port `80` to `targetPort: http` |
| Ports `30081` and `30080` | The Service patch in each overlay (`nodePort`) | A browser outside the cluster |
| `http://shop.shop-dev.svc.cluster.local` | Built from the Service name `shop` and the namespace `shop-dev` | `testkube/shop-e2e.yaml` (`baseUrl`). The test calls dev by this name, inside the cluster |
| `ENVIRONMENT` is `dev` or `prod` | The Deployment patch in each overlay | `app/server.js`, to draw the DEV or PROD banner |
| `interval: 10s` | The patch in `deploy/argocd/image-updater/kustomization.yaml` | The ConfigMap `argocd-image-updater-config`. The install file hands it to the controller as `IMAGE_UPDATER_INTERVAL` |
| Image Updater `v1.5.1` | The address under `resources:` in the same file | The controller image `quay.io/argoprojlabs/argocd-image-updater:v1.5.1` |
| The commit under test (`expectedSha`) | `pr.yml` passes the newest commit of the pull request | `shop-e2e` waits until `/version` in dev reports that commit. The build wrote the same commit into `app/build-info.json` |
| Check name `testkube-gate` | `pr.yml` (`name:` of the job) | The branch protection rule on `main` |
| Branch `demo-baseline` | `git push origin main:demo-baseline` | `baseline.yml` builds from it and points `prod` and `dev` back at it |

## If something does not update, follow the chain

Go from big to small. Stop at the first step that is wrong.

1. **Is the new image in the registry?** Open the run of the workflow in GitHub. The build step prints the image and its fingerprint.
2. **Did Image Updater see it?** `kubectl -n argocd logs deploy/argocd-image-updater-controller --tail=20`. Look for `Setting new image`.
3. **Did the application get it?** `kubectl -n argocd get application shop-dev -o jsonpath='{.spec.source.kustomize.images}'`. The fingerprint must be the one from step 1.
4. **Did the Deployment roll?** `kubectl -n shop-dev rollout status deploy/shop`.
5. **Does the page say so?** `curl http://<a node of the cluster>:30081/version`. The commit must be the one you pushed.
