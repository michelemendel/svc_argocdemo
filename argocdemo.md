# Argo CD homelab sandbox (svc_argocdemo)

Isolated GitOps playground: Argo CD in `argocd`, demo app in `argocdemo`. Stays in its own namespaces; does not manage anything else on the cluster.

| Piece       | Namespace   | Source                                                                 |
| ----------- | ----------- | ---------------------------------------------------------------------- |
| Argo CD     | `argocd`    | Helm                                                                   |
| Hello nginx | `argocdemo` | `ghcr.io/michelemendel/svc_argocdemo:<tag>` + manifests from this repo |

Git remote: `git@github.com:michelemendel/svc_argocdemo.git`

## Prerequisites

- `kubectl` with homelab context (`k` alias is fine)
- `helm` 3.x
- `docker` — build linux/amd64 images for homelab nodes
- SSH access to push this repo
- GHCR_TOKEN — classic GitHub PAT with `write:packages` in `.env` (see §1)
- Cluster has enough headroom for ~5–7 Argo CD pods

## 1. Build and push the hello image

App HTML lives in `apps/hello/index.html`, baked into the image via `apps/hello/Dockerfile`.

### Image tags (`IMAGE_TAG`)

`IMAGE_TAG` is the **version label** on the container image:

`ghcr.io/michelemendel/svc_argocdemo:<tag>`

| Command | Tag used | When |
| ------- | -------- | ---- |
| `make release` | git short SHA (e.g. `5d8a0e0`) | **Default for each release** — no need to pick a name |
| `make release IMAGE_TAG=v1.0` | `v1.0`, `v1.1`, … | Optional — if you prefer readable semver tags |
| `make docker-push IMAGE_TAG=dev` | `dev` | **First bring-up only** — matches initial `deployment.yaml` |

**You do not have to pass `IMAGE_TAG=v1.0`.** Either default (git SHA) or manual (`v1.x`) works. What matters for GitOps:

1. The tag on GHCR and in `deployment.yaml` must **match**.
2. The tag must **change on each release** so Kubernetes rolls out new pods (reusing `dev` without changing the manifest does not trigger a rollout).

`make release` updates GHCR and `deployment.yaml` only — it does **not** `git commit` or `git push`.

```bash
# .env (gitignored):
# GHCR_TOKEN=ghp_...

make docker-login
make build IMAGE_TAG=dev
make docker-push IMAGE_TAG=dev
```

First push creates the GHCR package (private by default).
Before Argo CD syncs the Deployment, create a pull secret in the cluster:

```bash
make ghcr-pull-secret
```

`deployment.yaml` references `ghcr-credentials` via `imagePullSecrets`.

Verify: [github.com/users/michelemendel/packages](https://github.com/users/michelemendel/packages) → container **svc_argocdemo**.

### Optional: make the GHCR package public

If you prefer pulls without a cluster secret:

1. Open [github.com/users/michelemendel/packages](https://github.com/users/michelemendel/packages)
2. Click the **svc_argocdemo** container package
3. **Package settings** (right-hand side or gear icon)
4. **Danger Zone** → **Change package visibility** → **Public**

Then remove `imagePullSecrets` from `deployment.yaml` and skip `make ghcr-pull-secret`.

## 2. Push manifests to GitHub

From this repo root:

```bash
git add apps/hello argocd/application.yaml argocdemo.md Makefile .gitignore
git commit -m "Add Argo CD hello demo with container image"
git push origin main
```

Argo CD clones from GitHub; the cluster never reads your Mac checkout directly.

## 3. Install Argo CD

```bash
helm repo add argo https://argoproj.github.io/argo-helm
helm repo update argo

k create namespace argocd

helm install argocd argo/argo-cd -n argocd --set server.service.type=ClusterIP

k wait -n argocd --for=condition=available deployment/argocd-server --timeout=300s
```

### UI login

```bash
# Port-forward (leave running in a terminal)
k port-forward svc/argocd-server -n argocd 8080:443

# Initial admin password (one-time secret; rotate after first login)
k -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d && echo
```

Open [https://localhost:8080](https://localhost:8080) (accept the self-signed cert). User: `admin`.

Optional CLI:

```bash
brew install argocd   # or see https://argo-cd.readthedocs.io/en/stable/cli_installation/
argocd login localhost:8080 --username admin --password '<from above>' --insecure
```

## 4. Register this repo (SSH, private)

Argo CD needs a deploy key to clone `git@github.com:michelemendel/svc_argocdemo.git`.

### 4a. Generate a deploy key (on your Mac)

```bash
ssh-keygen -t ed25519 -f ~/.ssh/svc_argocdemo_argocd -N "" -C "argocd-svc_argocdemo"
```

### 4b. Add the **public** key to GitHub

Repo → **Settings** → **Deploy keys** → **Add deploy key**

- Title: `svc_argocdemo`
- Key: contents of `~/.ssh/svc_argocdemo_argocd.pub`
- Allow write access: **off** (read-only is enough)

### 4c. Create Argo CD repository Secret

```bash
k create secret generic repo-svc-argocdemo -n argocd \
  --from-literal=type=git \
  --from-literal=url=git@github.com:michelemendel/svc_argocdemo.git \
  --from-file=sshPrivateKey=$HOME/.ssh/svc_argocdemo_argocd

k label secret repo-svc-argocdemo -n argocd \
  argocd.argoproj.io/secret-type=repository --overwrite
```

Verify in UI: **Settings** → **Repositories** → connection **Successful**.

> Do not commit the private key to git.

## 5. Create the Application

`argocd/application.yaml` points Argo CD at `apps/hello/` and deploys into `argocdemo`.

```bash
k apply -f argocd/application.yaml
```

In the UI: **Applications** → `hello` → **Sync** (first time) if not auto-synced yet.

Check workload:

```bash
k get pods,svc -n argocdemo
k describe pod -n argocdemo -l app=hello   # ImagePullBackOff → §1 pull secret or public package
```

### Hit the hello page

```bash
k port-forward -n argocdemo svc/hello 8888:80
```

Open [http://localhost:8888](http://localhost:8888) — you should see the HTML from `apps/hello/index.html`.

## 6. Test GitOps (edit → image → push → sync → rollout)

`argocd/application.yaml` already enables **automated sync** (`prune: false`, `selfHeal: false`).

### The loop

1. Edit `apps/hello/index.html`.
2. Publish a new image and bump `deployment.yaml`:

   ```bash
   make release
   ```

   Default: tags the image with the current **git short SHA**, pushes to GHCR, updates `apps/hello/deployment.yaml`.

   Or use a semver tag:

   ```bash
   make release IMAGE_TAG=v1.1
   ```

3. Commit and **git push** (Argo CD reads Git, not your Mac):

   ```bash
   git add apps/hello/index.html apps/hello/deployment.yaml
   git commit -m "Release hello page"
   git push
   ```

4. Argo CD detects the new commit (polls every ~3 minutes) and **syncs** automatically.
   Or click **Refresh** then **Sync** in the UI.
5. Kubernetes sees a new `image:` tag on the Deployment and performs a **rolling update** — new pods, new HTML. No manual `kubectl rollout restart`.
6. Reload [http://localhost:8888](http://localhost:8888).

Verify rollout:

```bash
k get deploy hello -n argocdemo -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
k rollout status deploy/hello -n argocdemo
```

**Safe defaults:** `prune: false` avoids deleting resources unexpectedly; `selfHeal: false` lets you `kubectl` debug without Argo CD immediately reverting.

## 7. Tear down

Order matters. Run from a machine with `kubectl` access.

### 7a. Remove the Application (stops managing hello)

```bash
kubectl delete application hello -n argocd
```

### 7b. Delete demo workload namespace

```bash
kubectl delete namespace argocdemo
```

### 7c. Remove repo credentials

```bash
kubectl delete secret repo-svc-argocdemo -n argocd
```

### 7d. Uninstall Argo CD

```bash
helm uninstall argocd -n argocd
kubectl delete namespace argocd
```

Wait until `kubectl get pods -n argocd` returns no resources (namespace terminating may take a minute).

### 7e. Optional — remove Argo CD CRDs (full cleanup)

Only if you want zero cluster trace of Argo CD:

```bash
kubectl get crd -o name | grep argoproj.io | xargs kubectl delete
```

Skip this step if you might reinstall soon; deleting CRDs removes all `Application` CRs cluster-wide.

### 7f. GitHub cleanup

- Remove deploy key: repo **Settings** → **Deploy keys**
- Archive or delete `svc_argocdemo` on GitHub when done learning
- Optional: delete GHCR package **svc_argocdemo**

Other cluster workloads are unaffected if you only followed this guide.

## Troubleshooting

| Symptom                               | Check                                                                                                                                                                        |
| ------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Repo connection failed                | Deploy key on GitHub; secret label `argocd.argoproj.io/secret-type=repository`; URL matches exactly                                                                          |
| App **Unknown** / sync error          | `kubectl describe application hello -n argocd`; path `apps/hello` exists on `main`                                                                                           |
| `ImagePullBackOff`                    | Run `make ghcr-pull-secret`; check `deployment.yaml` has `imagePullSecrets`; image exists: `docker pull ghcr.io/michelemendel/svc_argocdemo:<tag>` (needs login for private) |
| Old HTML after sync                   | Deployment image tag unchanged — run `make release` and commit `deployment.yaml`                                                                                             |
| `argocd-initial-admin-secret` missing | You already logged in once; reset password via [upstream docs](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/)                                    |

## File map

```text
svc_argocdemo/
├── argocdemo.md              ← this guide
├── Makefile                  ← docker-login, build, docker-push, release
├── argocd/
│   └── application.yaml      ← apply once; lives outside synced path
└── apps/hello/
    ├── Dockerfile
    ├── index.html            ← edit app content here
    ├── namespace.yaml
    ├── deployment.yaml       ← image tag bumped by make release
    └── service.yaml
```

`argocd/application.yaml` is **not** under `apps/hello/` so the hello Application does not try to manage itself.
