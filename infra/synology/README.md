# DSM certificate sync

cert-manager issues `storage.ducknet.io` on Helios using Cloudflare DNS-01.
DSM pulls the certificate daily and replaces it in place when it changes.

## Install

Once Flux reconciles the [Synology manifests](../../kubernetes/infrastructure/config/synology/),
check that the certificate is ready and the reader token is populated.

```sh
kubectl -n synology get certificate synology-tls
kubectl -n synology get secret dsm-certificate-reader
```

Temporarily enable SSH on port 932. Run the installer from the repository
root with `DSM_ADMIN` set to a DSM account with admin permissions.

Choose the command for the current state of the NAS.

```sh
# First install, when the certificate is missing
bash infra/synology/install.sh "$DSM_ADMIN" --stage

# Existing certificate, including reinstalls and token rotation
bash infra/synology/install.sh "$DSM_ADMIN"
```

Both commands install `/usr/local/sbin/cert-sync.sh` and the cluster CA and
reader token under `/usr/local/etc/cert-sync/`. Disable SSH afterwards.

`--stage` imports the certificate without assigning it. In Control Panel →
Security → Certificate → Settings → Configure, set only **System default**
to `storage.ducknet.io`. Reinstalls run a sync immediately.

## Schedule

In DSM Task Scheduler, create a user-defined script running as root daily
at **09:00 NAS time**.

```sh
/bin/sh /usr/local/sbin/cert-sync.sh --sync
```

Run it once and check **Action → View Result** for **Normal (0)**.
Verify [DSM HTTPS](https://storage.ducknet.io:5001/).

## Maintenance

- Reinstall after changing the script, cluster CA or reader token.
- The reader can only fetch `synology-tls`. Its token has no automatic expiry.
  To rotate it, delete the `dsm-certificate-reader` Secret in `synology`,
  wait for Flux and Kubernetes to recreate it, then reinstall.
- To revoke access permanently, remove the [token declaration](../../kubernetes/infrastructure/config/synology/reader-token.yaml),
  its Kustomize entry and the RoleBinding, then reconcile with pruning.
