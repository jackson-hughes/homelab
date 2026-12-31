{{- $multiDoc := semverCompare ">= 1.14.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
---
machine:
  sysctls:
    vm.nr_hugepages: "1024"
  network:
    $patch: delete
  features:
    stableHostname:
      $patch: delete
    rbac: true
    apidCheckExtKeyUsage: true
{{ if $multiDoc }}
  # KubeletConfig has no extraMounts field. Keep one legacy kubelet
  # definition for the /var/local hostPath used by VLAgent.
  kubelet:
    image: ghcr.io/siderolabs/kubelet:{{ .KubernetesVersion }}
    defaultRuntimeSeccompProfileEnabled: true
{{ else }}
  nodeLabels:
    openebs.io/engine: mayastor
  kubelet:
{{ end }}
    extraMounts:
      - destination: /var/local
        type: bind
        source: /var/local
        options:
          - bind
          - rshared
          - rw
{{ if $multiDoc }}
---
apiVersion: v1alpha1
kind: KubeletConfig
$patch: delete
---
apiVersion: v1alpha1
kind: KubeNodeConfig
labels:
  openebs.io/engine: mayastor
{{ end }}
