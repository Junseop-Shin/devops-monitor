# Installs the Windows agent as the service hostmon-agent. Run as administrator.
# Expects agent.yaml and token (the OTLP_TOKEN value, no newline) next to this script in C:\hostmon.
$ErrorActionPreference = 'Stop'
$V = '0.166.0'
$Dir = 'C:\hostmon'
$Exe = "$Dir\otelcol-contrib.exe"
$F = "otelcol-contrib_${V}_windows_amd64.tar.gz"
$Base = "https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v$V"

if (-not (Test-Path $Exe) -or -not ((& $Exe --version) -match $V)) {
  curl.exe -sSfL "$Base/$F" -o "$Dir\$F"
  curl.exe -sSfL "$Base/$F.sha256" -o "$Dir\$F.sha256"
  $want = (Get-Content "$Dir\$F.sha256").Split(' ')[0].ToLower()
  $got = (Get-FileHash "$Dir\$F" -Algorithm SHA256).Hash.ToLower()
  if ($want -ne $got) { throw "checksum mismatch for $F" }
  Get-Service hostmon-agent -ErrorAction SilentlyContinue | Stop-Service
  tar.exe -xzf "$Dir\$F" -C $Dir otelcol-contrib.exe
  Remove-Item "$Dir\$F", "$Dir\$F.sha256"
}

# Only SYSTEM and administrators may read the token.
icacls "$Dir\token" /inheritance:r /grant:r 'SYSTEM:R' 'Administrators:R' | Out-Null

& $Exe validate "--config=$Dir\agent.yaml"
if (-not (Get-Service hostmon-agent -ErrorAction SilentlyContinue)) {
  New-Service -Name hostmon-agent -DisplayName 'hostmon agent (OpenTelemetry Collector)' `
    -BinaryPathName "`"$Exe`" --config=`"$Dir\agent.yaml`"" -StartupType Automatic | Out-Null
}
# docker_stats fails the whole collector until Docker Desktop is up (after a reboot it waits for logon): retry every minute.
sc.exe failure hostmon-agent reset= 0 actions= restart/60000/restart/60000/restart/60000 | Out-Null
# The collector exits with an error rather than crashing; count that as a failure too.
sc.exe failureflag hostmon-agent 1 | Out-Null
Restart-Service hostmon-agent
Get-Service hostmon-agent
