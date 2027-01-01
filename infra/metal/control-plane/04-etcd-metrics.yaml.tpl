---
{{ if semverCompare ">= 1.15.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: EtcdMemberConfig
extraArgs:
  listen-metrics-urls: http://0.0.0.0:2381
{{ else -}}
cluster:
  etcd:
    extraArgs:
      listen-metrics-urls: http://0.0.0.0:2381
{{ end }}
---
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: etcd-metrics-ingress
portSelector:
  ports:
    - 2381
  protocol: tcp
ingress:
  - subnet: 10.244.0.0/16
  - subnet: 192.168.1.25/32
  - subnet: 192.168.1.26/32
  - subnet: 192.168.1.27/32
