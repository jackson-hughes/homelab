# Rolling Helios to Talos 1.15

The Git pin is the destination. **Do not run an unfiltered upgrade against it from 1.13.**
Use a maintenance window and a local checkout on the management network.
Finish each row on all three machines before advancing. Recheck patch releases if doing this later.

| Local `talosVersion` | Check before continuing |
| --- | --- |
| v1.13.14 | Start from the repo baseline v1.13.9 if confirmed live. Verify healthy etcd 3.6 on all three before crossing to 1.14. |
| v1.14.9 | Check etcd 3.7, the new Kubernetes and install documents, storage and host mounts. |
| v1.15.0 | Check the etcd documents, boot disk detection and containerd v4. Leave Git at this pin. |

Keep Kubernetes at v1.36.3 throughout. Both [1.14](https://docs.siderolabs.com/talos/v1.14/getting-started/support-matrix)
and [1.15](https://docs.siderolabs.com/talos/v1.15/getting-started/support-matrix) support 1.36.
If live versions differ, reconcile the pins before applying anything. TOPF rewrites component images.

## Preflight before each row

Use TOPF v0.7.0, the target release's talosctl, the **existing** secrets bundle in
`infra/metal/secrets.yaml`, and working Talos and Kubernetes contexts. TOPF upstream tests
0.7 against 1.14 and 1.15. Check its live dry run carefully on 1.13.
Save the previous config, secrets, installer reference and credentials securely off-cluster.
Confirm console access and a working Talos endpoint independent of the node being restarted.

From the repo root, change only `talosVersion` locally to the current row, then run these checks.
Use a fresh protected directory outside Git for each snapshot and render.

```bash
export TOPFCONFIG=infra/metal/topf.yaml
nodes=192.168.1.25,192.168.1.26,192.168.1.27
talosctl -n "$nodes" version
talosctl -n "$nodes" etcd status
talosctl -n 192.168.1.25 etcd members
talosctl -n 192.168.1.25 health
kubectl get nodes -o wide
kubectl get --raw='/readyz?verbose'
kubectl get pdb,pvc,vmi -A
kubectl -n openebs get diskpools,pods
./scripts/check-talos-version.sh
umask 077
backup=$(mktemp -d "$HOME/helios.XXXXXXXX")
talosctl -n 192.168.1.25 etcd snapshot "$backup/etcd.snapshot"
topf render -o "$backup/render"
topf upgrade --dry-run
```

- Verify the snapshot with a compatible `etcdutl snapshot status`. Verify separate application and volume backups. Check all six Mayastor pools, actual replica placement and available capacity. Plan downtime for single-copy volumes (`mayastor-1`, including Garage claims). Migrate or stop VMs that would block eviction. Keep disruption budgets enforced.
- Confirm the schematic includes i915, Intel ICE firmware and Intel microcode. Compare each NVMe EUI with `talosctl -n IP get disks -o yaml` and the [pool inventory](../../kubernetes/infrastructure/config/openebs/diskpools.yaml). Each selector must match exactly one OS disk. Check the static IP on enp110s0, gateway and resolver 192.168.1.1, API SAN and endpoint.
- Check for live-only changes. The repo has no multipath extension, custom webhook kubeconfigs or IPVS setting. Stop for migration if live state differs. Check all volumes are ready and resolve any extension mount errors before 1.15.

## One node at a time

Start with helios-01 (.25) if its workloads can move. Repeat for helios-02 (.26) and helios-03 (.27) only after the checks below. Keep confirmation, drain and stabilization enabled.

```bash
node=helios-01
ip=192.168.1.25
filter="^${node}$"
topf upgrade --nodes-filter "$filter" --dry-run
topf upgrade --nodes-filter "$filter"
talosctl -n "$ip" version
talosctl -n "$ip" get extensions
talosctl -n "$nodes" etcd status
talosctl -n "$ip" health
topf apply --nodes-filter "$filter" --dry-run --mode no-reboot
```

Review the diff before proceeding. TOPF uses the running version online and the pin for offline renders.
Stop on changes to cluster identity, CA material, encryption secrets, Kubernetes versions, node addresses or disks.
Expect the installer image to change. Moving the CRI fragment may restart CRI.
If a reboot is required, stop and plan a separate drained, single-node staged apply and reboot. Do not force a reboot mode.

```bash
topf apply --nodes-filter "$filter" --mode no-reboot
topf apply --nodes-filter "$filter" --dry-run --mode no-reboot
talosctl -n "$ip" health
talosctl -n "$nodes" etcd status
kubectl get nodes -o wide
kubectl -n openebs get diskpools,pods
kubectl get pods -A --field-selector "spec.nodeName=$node"
```

Require an empty second diff, three healthy voting members with one leader, Ready and schedulable nodes,
all pools online and all volumes fully replicated with no rebuilds. Check Mayastor hugepages and I/O,
VM health, load-balancer traffic, DNS, GPU workloads, VLAgent checkpoints and metrics scrapes.
After the third node, verify a cluster-wide `topf apply --dry-run --mode no-reboot` is clean before changing the pin.

## Changes to review

- [1.14 upgrade notes](https://docs.siderolabs.com/talos/v1.14/configure-your-talos-cluster/lifecycle-management/upgrading-talos).
  The explicit NoSchedule taint and load-balancer exclusion are removed. The PodSecurity exemptions include kube-system and openebs.
  Keep the legacy kubelet definition for the VLAgent bind mount until KubeletConfig supports it.
  Defer sandboxd isolation to a separate Mayastor and KubeVirt test. Review the generated secure EPHEMERAL mount and weekly trim.
  Check firewall exposure of etcd HTTP on 2383 (2379 is gRPC). The separate metrics listener stays on 2381, with scheduler and controller on 10259 and 10257.
- [1.15 upgrade notes](https://docs.siderolabs.com/talos/v1.15/configure-your-talos-cluster/lifecycle-management/upgrading-talos).
  TOPF supplies EtcdCAConfig. Metrics move into EtcdMemberConfig. Check `talosctl -n "$ip" get bootdisk` and `get systemdisk`.
  Review SMART polling and 512 MiB host reservation. The CRI runtime plugin key is unchanged by the containerd server table moves. Check CRI logs for ignored keys and verify device access.
- After the rollback window, remove obsolete template branches and intermediate CI jobs together. See [TOPF's upgrade guide](https://github.com/postfinance/topf/blob/v0.7.0/docs/upgrading-talos.md).

## If a step fails

Stop the rollout and keep the other two members up. A failed drain can leave an upgrade staged and the node cordoned.
Check its boot state, events and disruption budgets before deciding whether to resume. Never bypass eviction or quorum checks.
Capture service logs and inspect the console for automatic boot fallback. For manual `talosctl -n "$ip" rollback`,
first verify the previous slot, config readability and etcd compatibility. An OS rollback does not reverse an etcd version change,
restore data or undo an applied config. If new documents or the etcd cluster version prevent downgrade, repair forward.
Return the local pin to the recovered version and review TOPF's diff. If quorum is lost, stop routine upgrades and follow
[Talos disaster recovery](https://docs.siderolabs.com/talos/v1.15/build-and-extend-talos/cluster-operations-and-maintenance/disaster-recovery)
with the protected snapshot. Never bootstrap or reset during a routine upgrade.
