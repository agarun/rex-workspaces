$ErrorActionPreference = 'Stop'

$repo = 'agarun/rex-workspaces'
$target = 'x86_64-pc-windows-msvc'
$fromSource = 'see "Building from source" in the README: https://github.com/agarun/rex-workspaces#building-from-source'
$dir = if ($env:REX_WORKSPACES_DIR) { $env:REX_WORKSPACES_DIR } else { Join-Path $env:APPDATA 'rex\rex-workspaces' }
$version = if ($env:REX_WORKSPACES_VERSION) { $env:REX_WORKSPACES_VERSION } else { 'latest' }
$base = if ($version -eq 'latest') { "https://github.com/$repo/releases/latest/download" } else { "https://github.com/$repo/releases/download/$version" }

function Fail($message) {
  Write-Host "rex-workspaces: $message" -ForegroundColor Red
  exit 1
}

if (-not (Get-Command rex -ErrorAction SilentlyContinue)) {
  Fail 'rex is required: https://www.superlogical.com/rex/docs/installation'
}

$existing = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
if ($existing -and (($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Test-Path (Join-Path $dir '.git')))) {
  Fail "$dir is a link or git checkout from another install; not overwriting it"
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  $url = "$base/rex-workspaces-$target.zip"
  $zip = Join-Path $tmp 'archive.zip'
  try {
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
  } catch {
    Fail "download failed: $url; $fromSource"
  }
  Expand-Archive -LiteralPath $zip -DestinationPath $tmp
  $exe = Join-Path $tmp 'rex-workspaces\bin\rex-workspaces.exe'
  if (-not (Test-Path $exe)) { Fail "unexpected archive contents; $fromSource" }

  if ($existing) { Remove-Item -LiteralPath $dir -Recurse -Force }
  New-Item -ItemType Directory -Path (Split-Path $dir) -Force | Out-Null
  Copy-Item -LiteralPath (Join-Path $tmp 'rex-workspaces') -Destination $dir -Recurse

  Write-Host "Downloaded rex-workspaces ($target) to $dir"
  & (Join-Path $dir 'bin\rex-workspaces.exe') install
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
