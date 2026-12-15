# Etap 6: przekierowanie portu z lokalnej maszyny do Service'u w klastrze.
# localhost:$LocalPort --(tunel przez API server)--> svc/poke:80 --> Pod:8080
#
#   .\scripts\port-forward.ps1
#   .\scripts\port-forward.ps1 -LocalPort 9090 -Namespace poke
param(
    [string]$Namespace = $(if ($env:NAMESPACE) { $env:NAMESPACE } else { 'poke' }),
    [int]$LocalPort    = $(if ($env:LOCAL_PORT) { [int]$env:LOCAL_PORT } else { 8080 })
)

$ErrorActionPreference = 'Stop'

Write-Host "Czekam na gotowość Deploymentu..."
kubectl rollout status deploy/poke -n $Namespace --timeout=120s
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "Aplikacja:  http://localhost:$LocalPort"
Write-Host "Swagger UI: http://localhost:$LocalPort/swagger-ui.html"
Write-Host "Ctrl+C kończy przekierowanie."
kubectl port-forward -n $Namespace svc/poke "${LocalPort}:80"
exit $LASTEXITCODE
