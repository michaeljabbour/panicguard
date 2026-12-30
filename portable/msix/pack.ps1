<#
Makes the Microsoft Store package from programs that are already built. Needs only the Windows SDK, and signs nothing: the Store does that.

  cargo build --release --locked --features store --target x86_64-pc-windows-msvc      # with RUSTFLAGS=-C target-feature=+crt-static
  ./msix/pack.ps1 -Identity development -Arch x64 -Out ../dist

-Identity store uses the values from Partner Center in identity.json, and stops if they aren't there.
#>
[CmdletBinding()] param(
  [Parameter(Mandatory)][ValidateSet('development', 'store')][string]$Identity,
  [ValidateSet('x64', 'arm64')][string[]]$Arch = @('x64', 'arm64'),
  [Parameter(Mandatory)][string]$Out,
  [string]$Version      # only for trying an update. Otherwise it is the one in Cargo.toml
)
$ErrorActionPreference = 'Stop'; Set-StrictMode -Version Latest
$here = $PSScriptRoot; $portable = Split-Path $here
$triple = @{ x64 = 'x86_64-pc-windows-msvc'; arm64 = 'aarch64-pc-windows-msvc' }

if (-not $Version) { $Version = ([regex]'(?m)^version = "(.+?)"').Match((Get-Content "$portable/Cargo.toml" -Raw)).Groups[1].Value }
if ($Version -notmatch '^(\d+)\.(\d+)\.(\d+)$') { throw "The version should look like 0.6.2, not '$Version'" }
# The Store won't take a version that starts with 0, and keeps the last part for itself. One more on the first part keeps the order for ever: 0.6.2 is 1.6.2.0, and 1.0.0 is 2.0.0.0.
$parts = @(([int]$Matches[1] + 1), [int]$Matches[2], [int]$Matches[3], 0)
if ($parts | Where-Object { $_ -gt 65535 }) { throw "A part of $Version is too big for a package" }
$package = $parts -join '.'

$id = (Get-Content "$here/identity.json" -Raw | ConvertFrom-Json).$Identity
foreach ($k in 'name', 'publisher', 'publisherDisplayName', 'displayName', 'alias') { if (-not $id.$k) { throw "identity.json has no $k for $Identity. It comes from Partner Center, under Product identity: docs/STORE.md" } }

$bin = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" -ErrorAction SilentlyContinue | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $bin) { throw 'makeappx.exe is part of the Windows SDK, and it is not here' }
function Tool([string]$name) { & "$($bin.DirectoryName)\$name.exe" @args | Out-Host; if ($LASTEXITCODE) { throw "$name failed ($LASTEXITCODE)" } }

New-Item $Out -ItemType Directory -Force | Out-Null; $Out = (Resolve-Path $Out).Path
$stem = if ($Identity -eq 'store') { "theguard-$Version-store" } else { "theguard-$Version-development" }
$work = Join-Path ([IO.Path]::GetTempPath()) "theguard-msix-$PID"; $each = "$work\each"
New-Item $each -ItemType Directory -Force | Out-Null
try {
  foreach ($a in $Arch) {
    $d = "$work\$a"; New-Item $d -ItemType Directory | Out-Null
    foreach ($exe in 'theguard.exe', 'theguardw.exe') {
      $from = "$portable/target/$($triple[$a])/release/$exe"; if (-not (Test-Path $from)) { throw "$from isn't built" }
      # With Visual C++'s library inside, the package depends on nothing.
      if ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($from)) -match '(?i)vcruntime140') { throw "$exe needs vcruntime140.dll. Build it with RUSTFLAGS=-C target-feature=+crt-static" }
      Copy-Item $from $d
    }
    Copy-Item "$here/assets" $d -Recurse; Copy-Item "$portable/../LICENSE" "$d/LICENSE.txt"
    $x = Get-Content "$here/AppxManifest.xml" -Raw
    foreach ($k in @{ name = $id.name; publisher = $id.publisher; publisherDisplayName = $id.publisherDisplayName; displayName = $id.displayName; alias = $id.alias; version = $package; arch = $a }.GetEnumerator()) { $x = $x.Replace("{{$($k.Key)}}", [Security.SecurityElement]::Escape($k.Value)) }
    if ($x -match '\{\{') { throw 'The manifest still has something to fill in' }
    [IO.File]::WriteAllText("$d\AppxManifest.xml", $x)
    # Which picture suits which screen.
    Tool makepri createconfig /cf "$work\$a.xml" /dq en-US /o
    # One file with every size. Split by size, the others would have to be packages of their own.
    $c = [xml](Get-Content "$work\$a.xml" -Raw); $c.SelectNodes('//packaging') | ForEach-Object { [void]$_.ParentNode.RemoveChild($_) }; $c.Save("$work\$a.xml")
    Tool makepri new /pr $d /cf "$work\$a.xml" /mn "$d\AppxManifest.xml" /of "$d\resources.pri" /o
    Tool makeappx pack /d $d /p "$each\$stem-$a.msix" /h SHA256 /o
  }
  Tool makeappx bundle /d $each /p "$Out\$stem.msixbundle" /bv $package /o
} finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host "$Out\$stem.msixbundle, $($id.name) $package, $($Arch -join ' and ')"
