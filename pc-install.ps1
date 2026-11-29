param(
  [string]$Target = "192.168.18.225:5555",
  [switch]$NoStart
)

$repo = Split-Path -Parent $MyInvocation.MyCommand.Path
$remote = "/data/local/tmp/android-usb-wifi-router"

adb connect $Target | Out-Null
if ($LASTEXITCODE -ne 0) { throw "adb connect failed" }

adb -s $Target push "$repo" $remote
if ($LASTEXITCODE -ne 0) { throw "adb push failed" }

$flag = if ($NoStart) { " --no-start" } else { "" }
adb -s $Target shell "su -c `"sh $remote/install.sh$flag`""
if ($LASTEXITCODE -ne 0) { throw "install failed" }

Write-Host "Done. Config: $remote/config.env (copied to /data/adb/router/config.env on first install)"
