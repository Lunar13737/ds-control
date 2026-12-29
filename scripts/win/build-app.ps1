# Builds DS Control for Windows with its icon, manifest and version (XP-201).
#
#   powershell -ExecutionPolicy Bypass -File scripts\win\build-app.ps1 [-Configuration debug|release] [-Setup]
#
# The resources are compiled with the SDK's rc.exe and handed to the linker, not written into the finished program
# afterwards (gate.md, the XP-009 section). It builds into a folder of its own, .build\windows-app, because the linker
# argument would go into every program of an ordinary build. Puts everything the program needs into
# .build\windows-app\DS Control and prints the path of the program there. Installs nothing, signs nothing. -Setup also
# makes the file people download, one installer with all of it inside (setup.ps1), and prints its path.
[CmdletBinding()]
param([ValidateSet('debug', 'release')][string]$Configuration = 'release', [switch]$Setup)
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$version = ([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "VERSION is not a.b.c: $version" }
$numbers = $version.Replace('.', ',') + ',0'

$kits = "${env:ProgramFiles(x86)}\Windows Kits\10"
$kit = Get-ChildItem "$kits\bin" -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'x64\rc.exe') } |
    Sort-Object Name -Descending | Select-Object -First 1
if (-not $kit) { throw 'rc.exe not found: install the Windows SDK (scripts\win\bootstrap.ps1)' }

$scratch = Join-Path $root '.build\windows-app'
$work = Join-Path $scratch 'resources'
New-Item -ItemType Directory -Force $work | Out-Null

& node (Join-Path $root 'scripts\win\app-icon.mjs') (Join-Path $work 'app.ico')
if ($LASTEXITCODE -ne 0) { throw 'the icon could not be made' }

[IO.File]::WriteAllText((Join-Path $work 'app.manifest'), @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="DSControl" version="$version.0"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
</assembly>
"@)
# 1 ICON is what PlatformWindows.WindowsTray loads; 1 24 is the manifest's place.
[IO.File]::WriteAllText((Join-Path $work 'app.rc'), @"
#include <winver.h>
1 ICON "app.ico"
1 24 "app.manifest"
VS_VERSION_INFO VERSIONINFO
FILEVERSION $numbers
PRODUCTVERSION $numbers
FILEOS VOS_NT_WINDOWS32
FILETYPE VFT_APP
BEGIN
  BLOCK "StringFileInfo"
  BEGIN
    BLOCK "040904B0"
    BEGIN
      VALUE "FileDescription", "DS Control"
      VALUE "FileVersion", "$version"
      VALUE "ProductName", "DS Control"
      VALUE "ProductVersion", "$version"
    END
  END
  BLOCK "VarFileInfo"
  BEGIN
    VALUE "Translation", 0x0409, 1200
  END
END
"@, [Text.Encoding]::ASCII)

$resources = Join-Path $work 'app.res'
$include = Join-Path "$kits\Include" $kit.Name
& (Join-Path $kit.FullName 'x64\rc.exe') /nologo /I "$include\um" /I "$include\shared" /fo $resources (Join-Path $work 'app.rc')
if ($LASTEXITCODE -ne 0) { throw 'rc.exe failed' }

& (Join-Path $PSScriptRoot 'webview2.ps1')
function Build([string]$Product) {
    $build = @('build', '--package-path', $root, '-c', $Configuration, '--product', $Product, '--scratch-path', $scratch, '-Xlinker', $resources)
    # Through cmd: Windows PowerShell turns what a tool writes to its error stream into errors.
    $line = ($build | ForEach-Object { "`"$_`"" }) -join ' '
    & $env:ComSpec /d /s /c "`"swift $line 2>&1`"" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "swift build failed: $Product" }
    $made = Get-ChildItem $scratch -Recurse -Filter "$Product.exe" |
        Where-Object { $_.FullName -match [regex]::Escape($Configuration) -and -not $_.FullName.StartsWith("$app\") } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $made) { throw "the build left no $Product" }
    $made.FullName
}
function Mirror([string]$From, [string]$To) {
    & robocopy.exe $From $To /MIR /NJH /NJS /NDL /NFL /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "could not be copied: $From" }
}

# One folder that runs by itself on a Windows without Swift.
$app = Join-Path $scratch 'DS Control'
New-Item -ItemType Directory -Force $app | Out-Null
$programs = @((Build 'ds-control-windows'), (Build 'dsctl'), (Build 'ds-control-web-host'))
# XP-314: the helper for administrators' windows, with the one library of its own it needs; elevated.ps1 installs it.
$helper = Join-Path $app 'elevated'
New-Item -ItemType Directory -Force $helper | Out-Null
Copy-Item (Build 'ds-control-elevated') (Join-Path $helper 'ds-control-elevated.exe') -Force
& (Join-Path (Split-Path (Get-Command swift.exe).Source) 'llvm-objcopy.exe') --strip-debug (Join-Path $helper 'ds-control-elevated.exe')
Copy-Item (Join-Path $env:SystemRoot 'System32\VCRUNTIME140.dll') $helper -Force
Copy-Item $programs[0] (Join-Path $app 'DS Control.exe') -Force
Copy-Item $programs[1] (Join-Path $app 'dsctl.exe') -Force
Copy-Item $programs[2] (Join-Path $app 'ds-control-web-host.exe') -Force
# Their debug sections are two thirds of each program and nothing reads them on a user's computer.
$objcopy = Join-Path (Split-Path (Get-Command swift.exe).Source) 'llvm-objcopy.exe'
foreach ($program in 'DS Control.exe', 'dsctl.exe', 'ds-control-web-host.exe') {
    & $objcopy --strip-debug (Join-Path $app $program)
    if ($LASTEXITCODE -ne 0) { throw "could not strip $program" }
}

# The libraries they load, and those these load, as far as Swift's runtime has them; the rest is Windows' own.
$runtime = Split-Path (Get-Command swiftCore.dll).Source
$reader = Join-Path (Split-Path (Get-Command swift.exe).Source) 'llvm-readobj.exe'
$queue = [Collections.Generic.Queue[string]]::new()
$programs | ForEach-Object { $queue.Enqueue($_) }
$needed = @{}
while ($queue.Count) {
    foreach ($import in (& $reader --coff-imports $queue.Dequeue() | Select-String '^\s+Name: (.+\.dll)$')) {
        $library = $import.Matches[0].Groups[1].Value
        $file = Join-Path $runtime $library
        if (-not $needed[$library] -and (Test-Path $file)) { $needed[$library] = $file; $queue.Enqueue($file) }
    }
}
Get-ChildItem $app -Filter '*.dll' | Where-Object { -not $needed[$_.Name] } | Remove-Item
$needed.Values | ForEach-Object { Copy-Item $_ $app -Force }

# The interface (`npm run build` in ui makes it), the reminders' voices, and the browser extension to load by hand.
$dist = Join-Path $root 'ui\dist'
if (-not (Test-Path (Join-Path $dist 'index.html'))) { throw 'ui\dist is not there: run npm run build in ui' }
Mirror $dist (Join-Path $app 'ui')
Mirror (Join-Path $root 'assets\reminders') (Join-Path $app 'reminders')
# The dictionary the programs read their text from; the page has a copy of its own. Without it every menu shows raw names, except on
# the computer that built it: there the source folder's is found (2026-12-27).
Mirror (Join-Path $root 'locales') (Join-Path $app 'locales')
Mirror (Join-Path $root 'browser-extension') (Join-Path $app 'browser-extension')
Remove-Item (Join-Path $app 'browser-extension\tests') -Recurse
# XP-310: the driver behind the voice keyboard; the installer offers it, and so does the app.
$drivers = Join-Path $app 'drivers'
New-Item -ItemType Directory -Force $drivers | Out-Null
Copy-Item (& (Join-Path $PSScriptRoot 'usbip.ps1')) $drivers -Force
# The Agents' Skill, which the program fills in.
Mirror (Join-Path $root 'agent-skill') (Join-Path $app 'agent-skill')
# The setup guide the first-run guide hands to the user's own Agent.
Copy-Item (Join-Path $root 'docs\agent-setup.md') $app -Force
Copy-Item (Join-Path $root 'THIRD_PARTY_NOTICES.md'), (Join-Path $PSScriptRoot 'elevated.ps1') $app -Force
Copy-Item (Join-Path $root 'ui\LICENSE') (Join-Path $app 'UI-LICENSE.txt') -Force
# The license texts that go with every copy (scripts/check-package-licenses.mjs checks them below).
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $app 'DS-Control-MIT.txt') -Force
Copy-Item (Join-Path $root 'Vendor\opus\COPYING') (Join-Path $app 'Opus-COPYING.txt') -Force
Copy-Item (Join-Path $root 'Vendor\licenses\Swift-LICENSE.txt'), (Join-Path $root 'Vendor\licenses\ICU-LICENSE.txt') $app -Force
$licenses = Join-Path $app 'licenses'
if (Test-Path $licenses) { Remove-Item $licenses -Recurse -Force }
& robocopy.exe (Join-Path $root 'ui\node_modules') $licenses 'license*' 'notice*' 'copying*' /S /NJH /NJS /NDL /NFL /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw 'the licenses could not be copied' }
& node (Join-Path $root 'scripts\check-package-licenses.mjs') windows $app | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'a license text is missing from the package' }
# The texts of elevated.ps1, out of the dictionaries; the installer knows a folder of DS Control by this file.
$texts = [ordered]@{}
foreach ($language in @(@('zh', 'zh-Hans'), @('en', 'en'))) {
    $all = [IO.File]::ReadAllText((Join-Path $root "locales\$($language[1]).json")) | ConvertFrom-Json
    $texts[$language[0]] = [ordered]@{}
    foreach ($entry in $all.PSObject.Properties) { if ($entry.Name -match '^app\.installer\.') { $texts[$language[0]][$entry.Name] = $entry.Value } }
}
[IO.File]::WriteAllText((Join-Path $app 'install.json'), ($texts | ConvertTo-Json))
# Nothing in it may name this computer's folders: the path has the user's name in it.
$latin = [Text.Encoding]::GetEncoding(28591)
$own = @($root, $env:USERPROFILE) | ForEach-Object { "$_\"; "$_\".Replace('\', '/'); "$_\".Replace('\', '\\') } | Select-Object -Unique
$own += @($own | ForEach-Object { $latin.GetString([Text.Encoding]::Unicode.GetBytes($_)) })
$leaks = foreach ($file in Get-ChildItem $app -Recurse -File) {
    $content = $latin.GetString([IO.File]::ReadAllBytes($file.FullName))
    if ($own | Where-Object { $content.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) { $file.FullName }
}
if ($leaks) { throw "these files have a path of this computer in them: $($leaks -join ', ')" }
Join-Path $app 'DS Control.exe'
if ($Setup) { & (Join-Path $PSScriptRoot 'setup.ps1') -App $app -Out (Join-Path $scratch "DS-Control-$version-windows-x64.exe") }
exit 0
