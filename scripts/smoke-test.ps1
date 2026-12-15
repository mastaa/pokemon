# Etap 6/7: prosty test działania aplikacji.
#   .\scripts\smoke-test.ps1                                     # przez port-forward (localhost:8080)
#   .\scripts\smoke-test.ps1 -BaseUrl http://poke.localhost:8081 # przez Ingress
#   $env:BASE_URL='http://poke.localhost:8081'; .\scripts\smoke-test.ps1
# Działa w Windows PowerShell 5.1 i PowerShell 7+.
param(
    [string]$BaseUrl = $(if ($env:BASE_URL) { $env:BASE_URL } else { 'http://localhost:8080' })
)

$script:fail = 0

function Get-StatusCode([string]$Url) {
    # HttpWebRequest bez podążania za przekierowaniami (Swagger UI ma zwrócić 302)
    # i bez wyjątków dla 4xx/5xx – tak jak curl -w '%{http_code}'.
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.AllowAutoRedirect = $false
        $req.Timeout = 10000
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $resp.Close()
        return $code
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            $code = [int]$_.Exception.Response.StatusCode
            $_.Exception.Response.Close()
            return $code
        }
        return '000'
    } catch {
        if ($_.Exception.InnerException -is [System.Net.WebException] -and $_.Exception.InnerException.Response) {
            $r = $_.Exception.InnerException.Response
            $code = [int]$r.StatusCode
            $r.Close()
            return $code
        }
        return '000'
    }
}

function Test-Endpoint([string]$Name, [string]$Path, [int]$Expected) {
    $code = Get-StatusCode "$BaseUrl$Path"
    if ("$code" -eq "$Expected") {
        Write-Host ("  [OK]   {0,-28} {1} -> {2}" -f $Name, $Path, $code) -ForegroundColor Green
    } else {
        Write-Host ("  [FAIL] {0,-28} {1} -> {2} (oczekiwano {3})" -f $Name, $Path, $code, $Expected) -ForegroundColor Red
        $script:fail = 1
    }
}

Write-Host "Testuję $BaseUrl"
Test-Endpoint "liveness"            "/actuator/health/liveness"   200
Test-Endpoint "readiness"           "/actuator/health/readiness"  200
Test-Endpoint "frontend (Angular)"  "/"                           200
Test-Endpoint "API - pikachu"       "/api/pokemon/pikachu"        200
Test-Endpoint "API - lista"         "/api/pokemon?limit=5"        200
Test-Endpoint "API - brak pokemona" "/api/pokemon/nie-ma-takiego" 404
Test-Endpoint "Swagger UI"          "/swagger-ui.html"            302

Write-Host ""
Write-Host "Konfiguracja instancji (/api/info):"
try {
    $info = Invoke-WebRequest -Uri "$BaseUrl/api/info" -UseBasicParsing -TimeoutSec 10
    Write-Host $info.Content
} catch {
    Write-Host "(brak odpowiedzi: $($_.Exception.Message))"
}

exit $script:fail
