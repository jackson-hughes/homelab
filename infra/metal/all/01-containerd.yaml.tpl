---
{{ if semverCompare ">= 1.14.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: CRICustomizationConfig
name: device-ownership
content: |
  [plugins."io.containerd.cri.v1.runtime"]
    device_ownership_from_security_context = true
{{ else -}}
machine:
  files:
    - content: |
        [plugins."io.containerd.cri.v1.runtime"]
          device_ownership_from_security_context = true
      path: /etc/cri/conf.d/20-customization.part
      op: create
{{ end }}
