# Script automatizado de despliegue en Kubernetes local (Kind) para fitactive-ecommerce.
# Mitiga Puntos Únicos de Falla (SPOF) mediante réplicas, PVC, HPA y Secrets.

$ErrorActionPreference = "Stop"

$ClusterName = "fitactive-cluster"
$Namespace = "fitactive"
$BackendImage = "fitactive-ecommerce-local-backend:latest"
$FrontendImage = "fitactive-ecommerce-local-frontend:latest"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir

Write-Host "=== 1. Verificando herramientas (docker, kind, kubectl) ===" -ForegroundColor Cyan
foreach ($cmd in @("docker", "kind", "kubectl")) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        throw "No se encontró '$cmd' en el PATH. Instálalo antes de continuar."
    }
}

Write-Host "=== 2. Verificando o creando clúster Kind '$ClusterName' ===" -ForegroundColor Cyan
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$existingClusters = kind get clusters 2>$null
$ErrorActionPreference = $prevEAP
if ($existingClusters -contains $ClusterName) {
    Write-Host "El clúster '$ClusterName' ya existe. Reutilizándolo..." -ForegroundColor Green
} else {
    kind create cluster --name $ClusterName
}

kubectl config use-context "kind-$ClusterName" | Out-Null

Write-Host "=== 2.5. Verificando o instalando metrics-server (para HPA) ===" -ForegroundColor Cyan
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = "Continue"
kubectl get deployment metrics-server -n kube-system 2>$null | Out-Null
$metricsExists = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = $prevEAP

if ($metricsExists) {
    Write-Host "metrics-server ya está instalado en kube-system." -ForegroundColor Green
} else {
    # En Kind los kubelets usan certificados autofirmados; se parcha --kubelet-insecure-tls para habilitar métricas.
    kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
    kubectl patch deployment metrics-server -n kube-system --type='json' -p='[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-insecure-tls"}]'
    kubectl rollout status deployment/metrics-server -n kube-system --timeout=120s
}

Write-Host "=== 3. Cargando imágenes Docker locales en Kind ===" -ForegroundColor Cyan
kind load docker-image $BackendImage --name $ClusterName
kind load docker-image $FrontendImage --name $ClusterName

Write-Host "=== 4. Aplicando Namespace, ConfigMap base y PVC ===" -ForegroundColor Cyan
kubectl apply -f (Join-Path $ScriptDir "00-namespace.yaml")
kubectl apply -f (Join-Path $ScriptDir "01-config-secrets.yaml")
kubectl apply -f (Join-Path $ScriptDir "02-pvc.yaml")

Write-Host "=== 5. Poblando Secret 'fitactive-secrets' desde .env.azure (o .env) ===" -ForegroundColor Cyan
$EnvFile = Join-Path $RepoRoot ".env.azure"
if (-not (Test-Path $EnvFile)) {
    $EnvFile = Join-Path $RepoRoot ".env"
    Write-Host "No se encontró .env.azure en la raíz; usando .env como respaldo." -ForegroundColor Yellow
}
if (-not (Test-Path $EnvFile)) {
    throw "No se encontró ni .env.azure ni .env en '$RepoRoot'."
}

$SecretKeys = @(
    "DATABASE_URL",
    "DIRECT_URL",
    "SUPABASE_URL",
    "SUPABASE_ANON_KEY",
    "EXTERNAL_BAAS_API_KEY",
    "ADMIN_EMAIL",
    "ADMIN_PASSWORD",
    "INVENTORY_EMAIL",
    "INVENTORY_PASSWORD",
    "MP_ACCESS_TOKEN",
    "MP_WEBHOOK_SECRET",
    "MP_TEST_BUYER_EMAIL",
    "MP_WEBHOOK_URL"
)

# Se construyen argumentos --from-literal limpiando comillas envolventes para evitar errores en Prisma/URLs.
$SecretArgs = @("create", "secret", "generic", "fitactive-secrets", "-n", $Namespace, "--dry-run=client", "-o", "yaml")
Get-Content $EnvFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -and -not $line.StartsWith("#") -and $line.Contains("=")) {
        $parts = $line -split "=", 2
        $key = $parts[0].Trim()
        $val = $parts[1].Trim()
        if (($val.StartsWith('"') -and $val.EndsWith('"')) -or ($val.StartsWith("'") -and $val.EndsWith("'"))) {
            $val = $val.Substring(1, $val.Length - 2)
        }
        if ($SecretKeys -contains $key) {
            $SecretArgs += "--from-literal=$key=$val"
        }
    }
}

$SecretYaml = & kubectl @SecretArgs
$SecretYaml | kubectl apply -f -

Write-Host "=== 6. Desplegando Backend, Frontend y HPA ===" -ForegroundColor Cyan
kubectl apply -f (Join-Path $ScriptDir "03-backend.yaml")
kubectl apply -f (Join-Path $ScriptDir "04-frontend.yaml")
kubectl apply -f (Join-Path $ScriptDir "05-hpa.yaml")

Write-Host "=== 7. Esperando a que los Deployments estén listos ===" -ForegroundColor Cyan
kubectl rollout status deployment/backend-deployment -n $Namespace --timeout=180s
kubectl rollout status deployment/frontend-deployment -n $Namespace --timeout=180s

Write-Host "=== 8. Estado actual del clúster ($Namespace) ===" -ForegroundColor Green
kubectl get all,pvc,hpa -n $Namespace

Write-Host "=== 9. Abriendo port-forward en http://localhost:8080 (Ctrl+C para detener) ===" -ForegroundColor Cyan
kubectl port-forward -n $Namespace svc/frontend-service 8080:80
