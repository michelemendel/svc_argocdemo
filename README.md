# svc_argocdemo

Standalone Argo CD learning repo. Nginx hello app as a container image on GHCR.

See [argocdemo.md](argocdemo.md) for install, image build, sync, and tear-down.

```bash
make help          # build, docker-push, release
make docker-login  # GHCR_TOKEN in .env
make release       # edit index.html first
```