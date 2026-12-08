# Week 04 troubleshooting lab (PowerShell): creates five broken "web -> api" pairs.
# Every resource is labelled week04-lab=true so teardown.ps1 removes exactly these and nothing else.
# Do not read this file before doing exercise 5: the commands below are the answers.
$ErrorActionPreference = 'Stop'

$Image = 'week04-relay:1.0'
$Labels = @('--label', 'course=docker-practice', '--label', 'week04-lab=true')

if (-not (docker images -q $Image)) { docker build -q -t $Image (Join-Path $PSScriptRoot '..\app') | Out-Null }
& (Join-Path $PSScriptRoot 'teardown.ps1') | Out-Null

function Start-Svc([string]$Service, [string[]]$Arguments) {
    docker run -d @Labels -e "SERVICE_NAME=$Service" @Arguments $Image | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "failed to start $Service" }
}
function New-LabNetwork([string[]]$Arguments) {
    docker network create @Labels @Arguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "failed to create network $($Arguments[-1])" }
}

# lab1
Start-Svc lab1-api @('--name', 'lab1-api')
Start-Svc lab1-web @('--name', 'lab1-web', '-p', '127.0.0.1:18201:8080', '-e', 'UPSTREAM_URL=http://lab1-api:8080/whoami')

# lab2
New-LabNetwork @('lab2-net')
Start-Svc lab2-api @('--name', 'lab2-api', '--network', 'lab2-net', '-p', '127.0.0.1:18212:8080')
Start-Svc lab2-web @('--name', 'lab2-web', '--network', 'lab2-net', '-p', '127.0.0.1:18202:8080', '-e', 'UPSTREAM_URL=http://lab2-api:18212/whoami')

# lab3
New-LabNetwork @('lab3-net')
Start-Svc lab3-api @('--name', 'lab3-api', '--network', 'lab3-net', '-e', 'BIND_HOST=127.0.0.1')
Start-Svc lab3-web @('--name', 'lab3-web', '--network', 'lab3-net', '-p', '127.0.0.1:18203:8080', '-e', 'UPSTREAM_URL=http://lab3-api:8080/whoami')

# lab4
New-LabNetwork @('lab4-front')
New-LabNetwork @('lab4-back')
Start-Svc lab4-api @('--name', 'lab4-api', '--network', 'lab4-back')
$lab4Ip = (docker inspect lab4-api | ConvertFrom-Json)[0].NetworkSettings.Networks.'lab4-back'.IPAddress
Start-Svc lab4-web @('--name', 'lab4-web', '--network', 'lab4-front', '-p', '127.0.0.1:18204:8080', '-e', "UPSTREAM_URL=http://${lab4Ip}:8080/whoami")

# lab5
New-LabNetwork @('--internal', 'lab5-net')
Start-Svc lab5-web @('--name', 'lab5-web', '--network', 'lab5-net', '-p', '127.0.0.1:18205:8080', '-e', 'UPSTREAM_URL=http://example.com/')

@'
Lab is up. Each web service should return {"ok": true, ...} from /upstream:

  lab1  curl.exe -s http://127.0.0.1:18201/upstream
  lab2  curl.exe -s http://127.0.0.1:18202/upstream
  lab3  curl.exe -s http://127.0.0.1:18203/upstream
  lab4  curl.exe -s http://127.0.0.1:18204/upstream
  lab5  curl.exe -s http://127.0.0.1:18205/upstream

None of them do. Diagnose each one; exercises/README.md (exercise 5) has the rules.
Remove everything with: .\teardown.ps1
'@
