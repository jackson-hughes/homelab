{{ if semverCompare ">= 1.14.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
# Keep the existing workload namespaces through the rolling upgrade.
# Test sandboxd with Mayastor and KubeVirt separately.
apiVersion: v1alpha1
kind: SecurityProfileConfig
$patch: delete
{{ end }}
