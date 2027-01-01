---
{{ if semverCompare ">= 1.14.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: KubeAPIServerConfig
certExtraSANs:
  - kube.helios.ducknet.io
{{ else -}}
cluster:
  apiServer:
    certSANs:
      - kube.helios.ducknet.io
    disablePodSecurityPolicy: true
{{ end }}
