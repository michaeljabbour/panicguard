<#
Installs the development package on a throwaway Windows, uses it the way a person and an agent would, updates it and removes it.
Needs an administrator, because Windows must trust the test certificate. That certificate and the package are taken away again at the end.

  ./msix/test.ps1 -Bundle ../dist/theguard-0.6.1-development.msixbundle -Newer <the same, one version on> -Tests <the test program cargo built>
#>
[CmdletBinding()] param([Parameter(Mandatory)][string]$Bundle, [Parameter(Mandatory)][string]$Newer, [Parameter(Mandatory)][string]$Tests)
$ErrorActionPreference = 'Stop'; Set-StrictMode -Version Latest
if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue }
$id = (Get-Content "$PSScriptRoot/identity.json" -Raw | ConvertFrom-Json).development
$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
# Not the usual temporary folder: that is inside AppData, where Windows would hide what a packaged program writes.
$tmp = "$env:USERPROFILE\theguard-msix-test-$PID"; New-Item $tmp -ItemType Directory | Out-Null
$alias = "$env:LOCALAPPDATA\Microsoft\WindowsApps\$($id.alias)"; $plain = "$env:LOCALAPPDATA\theguard"; $cert = $null

function Say([string]$what) { Write-Host "ok  $what" }
function Until([string]$what, [scriptblock]$is, [int]$seconds = 20) { $end = (Get-Date).AddSeconds($seconds); while (-not (& $is)) { if ((Get-Date) -gt $end) { throw "Not so after $seconds seconds: $what" }; Start-Sleep -Milliseconds 300 }; Say $what }
function Inside([string]$test, [string]$set) {
  Set-Content "$tmp\inside.cmd" "@set $set`r`n@`"$tmp\inside.exe`" --ignored --exact store::imp::tests::$test"
  Invoke-CommandInDesktopPackage -PackageFamilyName $family -AppId TheGuard -Command cmd.exe -Args "/c `"$tmp\inside.cmd`"" -PreventBreakaway
}
# A program TheGuard has paused. Its threads all wait because something suspended them.
function Paused($p) { $t = @((Get-Process -Id $p.Id).Threads); -not @($t | Where-Object { $_.ThreadState -ne 'Wait' -or $_.WaitReason -ne 'Suspended' }).Count }
function PauseOne { $p = Start-Process ping.exe '-t 127.0.0.1' -WindowStyle Hidden -PassThru; Start-Sleep 1; Inside 'pauses_one_program' "TG_PAUSE=$($p.Id)"; Until 'a program is paused' { Paused $p } | Out-Null; $p }
function Guards { @(Get-CimInstance Win32_Process -Filter "Name='theguard.exe'" | Where-Object { $_.CommandLine -match '--guard' -and $_.ExecutablePath -like '*\WindowsApps\*' }) }
Add-Type -Namespace Win -Name Id -MemberDefinition '
  [DllImport("kernel32")] public static extern System.IntPtr OpenProcess(uint a, bool i, uint p);
  [DllImport("kernel32")] public static extern bool CloseHandle(System.IntPtr h);
  [DllImport("kernel32", CharSet = CharSet.Unicode)] public static extern int GetPackageFamilyName(System.IntPtr h, ref uint n, System.Text.StringBuilder s);
  public static string Family(uint pid) { var h = OpenProcess(0x1000, false, pid); if (h == System.IntPtr.Zero) return "?"; uint n = 256; var s = new System.Text.StringBuilder(256); int r = GetPackageFamilyName(h, ref n, s); CloseHandle(h); return r == 0 ? s.ToString() : ""; }'

try {
  $cert = New-SelfSignedCertificate -Type Custom -Subject $id.publisher -KeyUsage DigitalSignature -CertStoreLocation Cert:\CurrentUser\My -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}') -NotAfter (Get-Date).AddDays(2)
  Export-Certificate -Cert $cert -FilePath "$tmp\test.cer" | Out-Null; Import-Certificate "$tmp\test.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
  $signed = foreach ($b in $Bundle, $Newer) { $to = "$tmp\$(Split-Path $b -Leaf)"; if (Test-Path $to) { $to = "$tmp\newer.msixbundle" }; Copy-Item $b $to; & $signtool.FullName sign /fd SHA256 /sha1 $cert.Thumbprint $to | Out-Host; if ($LASTEXITCODE) { throw 'signtool failed' }; $to }

  Add-AppxPackage $signed[0]; $p = Get-AppxPackage $id.name; if (-not $p) { throw 'It is not installed' }; $family = $p.PackageFamilyName
  $data = "$env:LOCALAPPDATA\Packages\$family\LocalState\theguard"; $before = Test-Path $plain; Say "installed $($p.PackageFullName)"

  # As a person: from Start.
  Start-Process explorer.exe "shell:AppsFolder\$family!TheGuard"
  Until 'opened from Start, it watches from the tray' { @(Guards).Count -eq 1 }
  $guard = @(Guards)[0].ProcessId; if ([Win.Id]::Family($guard) -ne $family) { throw "The guard runs outside its package: '$([Win.Id]::Family($guard))'" }; Say 'the guard has the package''s identity'
  if (Get-Process theguardw -ErrorAction SilentlyContinue) { throw 'The opener stayed' }; Say 'the opener has gone'
  Until 'its records are in the package''s own folder' { Test-Path "$data\settings.json" }
  if (-not $before -and (Test-Path $plain)) { throw 'It wrote outside its package' }
  Start-Process explorer.exe "shell:AppsFolder\$family!TheGuard"; Start-Sleep 4; if (@(Guards).Count -ne 1) { throw "Opened twice, there are $(@(Guards).Count)" }; Say 'opened twice, there is still one'

  # As an agent: by name, from outside the package.
  $see = & $alias --json | ConvertFrom-Json; if ($see.schema -ne 1 -or -not $see.apps) { throw 'No reading' }; Say 'it reads this computer from a terminal'
  $ask = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}', '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"claim","arguments":{"mb":64,"why":"a test","minutes":1}}}'
  $answers = @($ask | & $alias --mcp | ForEach-Object { $_ | ConvertFrom-Json }); $claim = $answers[1].result.content[0].text | ConvertFrom-Json
  if ($claim.answer -notin 'go', 'wait', 'too_big') { throw "The guard didn't answer an agent: $($answers[1] | ConvertTo-Json -Depth 9 -Compress)" }; Say "an agent claims memory over MCP: $($claim.answer)"

  # Inside the package: what only a program with its identity can do.
  Copy-Item $Tests "$tmp\inside.exe"; $told = "$tmp\told.txt"
  Inside 'inside_the_package' "TG_IN_PACKAGE=$told"
  Until 'opening at login goes through Windows, and the Store does the updates' { Test-Path $told } 30
  $r = Get-Content $told -Raw; if ($r -ne 'ok') { throw "Inside the package: $r" }

  # An update, as the Store does one: the running app is closed, and its records stay.
  Set-Content "$data\kept.txt" 'kept'; $ping = PauseOne
  Add-AppxPackage $signed[1] -ForceApplicationShutdown; $new = Get-AppxPackage $id.name; if ([version]$new.Version -le [version]$p.Version) { throw "Still $($new.Version)" }
  Until 'the update let go of what was paused' { -not (Paused $ping) } 3; Stop-Process -Id $ping.Id
  if ((Get-Content "$data\kept.txt") -ne 'kept') { throw 'An update lost the records' }; Say "updated to $($new.Version), with its records"
  Start-Process explorer.exe "shell:AppsFolder\$family!TheGuard"; Until 'it opens after the update' { @(Guards).Count -eq 1 }

  # Removed while it's watching and something is paused, as a person would from Start.
  $ping = PauseOne; Remove-AppxPackage $new.PackageFullName
  Until 'removing it let go of what was paused' { -not (Paused $ping) } 3; Stop-Process -Id $ping.Id
  Until 'removed, it leaves nothing behind' { -not (Test-Path $data) -and -not (Test-Path $alias) -and ($before -or -not (Test-Path $plain)) }
} finally {
  Get-Process ping -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Get-Process theguard -ErrorAction SilentlyContinue | Where-Object Path -like '*\WindowsApps\*' | Stop-Process -Force -ErrorAction SilentlyContinue
  Get-AppxPackage $id.name | ForEach-Object { Remove-AppxPackage $_.PackageFullName -ErrorAction SilentlyContinue }
  if ($cert) { Remove-Item "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)", "Cert:\CurrentUser\My\$($cert.Thumbprint)" -ErrorAction SilentlyContinue }
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
