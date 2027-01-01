{{- $disk := "/dev/disk/by-id/nvme-eui.002538b921b6cf77" -}}
---
{{ if semverCompare ">= 1.14.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: UnattendedInstallConfig
provisioning:
  diskSelector:
    match: '"{{ $disk }}" in disk.symlinks'
{{ else -}}
machine:
  install:
    disk: {{ $disk }}
{{ end }}
