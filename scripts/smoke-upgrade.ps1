# Called only on disposable hosted runner, before exact candidate HTA is closed.
param(
  [Parameter(Mandatory=$true)][string]$OldSdk,
  [Parameter(Mandatory=$true)][string]$NewSdk,
  [Parameter(Mandatory=$true)][string]$InstallerJs,
  [Parameter(Mandatory=$true)][string]$MingwGpp,
  [string]$OldInstaller
)
$ErrorActionPreference = 'Stop'
if (!$env:GITHUB_ACTIONS -or !$env:RUNNER_TEMP) { throw 'Hosted runner required' }
$old = (Resolve-Path -LiteralPath $OldSdk).Path
$new = (Resolve-Path -LiteralPath $NewSdk).Path
$js = (Resolve-Path -LiteralPath $InstallerJs).Path
$gpp = (Resolve-Path -LiteralPath $MingwGpp).Path
$cl = (Get-Command cl.exe -ErrorAction Stop).Source
if ($OldInstaller) {
  if ((Get-FileHash -LiteralPath $OldInstaller -Algorithm SHA256).Hash -ne 'CFDB1E826B8F746DE2D2AE3F3E8FD47FB557B164E6998D59AB6573DCC5749070') { throw 'Incorrect official 25.11.1 installer digest' }
  if (!$old.StartsWith([IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Old installer payload must be in runner temp' }
} elseif ((git -C $old rev-parse HEAD) -ne '52fea90198f8f59bb6db7bdf3b1d87937df1dfd1') { throw 'Incorrect 25.11.0 public SDK revision' }
$fixture = Join-Path $env:RUNNER_TEMP ("xege-25-11-upgrade-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture | Out-Null
function Snapshot([string]$root) {
    @(Get-ChildItem -LiteralPath $root -File -Recurse | ForEach-Object {
      $_.FullName.Substring($root.Length).TrimStart('\') + ' ' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    } | Sort-Object)
}
function AssertSnapshot($before,$after,[string]$label) {
    if (($before.Count -ne $after.Count) -or (Compare-Object $before $after)) { throw "Unexpected filesystem changes: $label" }
}
function Seed([string]$sdk,[string]$dest,[string]$kind) {
    New-Item -ItemType Directory -Path "$dest\include","$dest\lib" -Force | Out-Null
    Copy-Item -LiteralPath "$sdk\include\ege.h","$sdk\include\graphics.h","$sdk\include\ege" -Destination "$dest\include" -Recurse -Force
    if ($kind -eq 'vs' -or $kind -eq 'v141') {
      foreach ($a in @('x86','x64')) {
        $d = if ($a -eq 'x64') {'amd64'} else {$a}
        New-Item -ItemType Directory -Path "$dest\lib\$d" -Force | Out-Null
        Copy-Item -LiteralPath "$sdk\lib\msvc\$a\graphics.lib","$sdk\lib\msvc\$a\graphicsd.lib" -Destination "$dest\lib\$d" -Force
      }
    } else {
      $variant = if ($kind -eq 'legacy') {'devcpp'} else {'mingw64'}
      Copy-Item -LiteralPath "$sdk\lib\$variant\libgraphics.a" -Destination "$dest\lib" -Force
    }
    'unrelated user header' | Set-Content -LiteralPath "$dest\include\ege\unrelated-user.h"
    'unrelated user lib' | Set-Content -LiteralPath "$dest\lib\unrelated-user.a"
}
try {
    $runner = Join-Path $fixture 'call.js'
    $body = @'
var window = { log: function(message,type) { WScript.Echo(String(message)); } };
var args = WScript.Arguments;
var dest = args.Item(0), kind = args.Item(1), action = args.Item(2), sdk = args.Item(3);
var ide = {
  path:dest, found:true, supported:true, egeInstalled:true,
  type:kind === 'legacy' ? 'devcpp' : kind === 'v141' ? 'vs' : kind,
  name:kind === 'mingw' ? 'MinGW-w64 isolated fixture' : kind === 'vs' ? 'Visual Studio isolated fixture' : 'Dev-C++ isolated fixture',
  includePath:dest + '\\include', libPath:dest + '\\lib'
};
if (kind==='vs' || kind==='v141') {
  ide.msvcPath=dest;
  ide.msvcVersion=kind==='v141' ? '14.16.27023' : String(new ActiveXObject('WScript.Shell').ExpandEnvironmentStrings('%VCToolsVersion%')).replace(/\\+$/, '');
}
var result;
Installer[action]([ide],function(){},function(ok,message){result=ok; WScript.Echo(message);},sdk);
WScript.Quit(result===true ? 0 : result===false ? 1 : 2);
'@
    ((Get-Content -LiteralPath $js -Raw -Encoding UTF8) + "`r`n" + $body) | Set-Content -LiteralPath $runner -Encoding Unicode
    $cscript = Join-Path $env:SystemRoot 'System32\cscript.exe'
    function InvokeFixture([string]$dest,[string]$kind,[string]$action,[bool]$expected) {
      & $cscript //nologo $runner $dest $kind $action $new
      if ($LASTEXITCODE -ne $(if ($expected) {0} else {1})) { throw "Unexpected $kind $action result: $LASTEXITCODE" }
    }
    $main = Join-Path $fixture 'consumer.cpp'
    @'
#include <graphics.h>
int main() {
    PIMAGE img = newimage(64,64);
    if (!img) return 1;
    putpixel(13,17,RED,img);
    bool pass=getpixel(13,17,img)==RED;
    delimage(img);
    return pass?0:2;
}
'@ | Set-Content -LiteralPath $main -Encoding ascii
    function BuildConsumer([string]$dest,[string]$kind,[string]$phase) {
      $out = Join-Path $fixture "$kind-$phase.exe"
      if ($kind -eq 'vs') {
        & $cl /nologo /EHsc /MD /utf-8 /D__STDC_LIMIT_MACROS /D_USE_MATH_DEFINES "/I$dest\include" "/Fo$fixture\consumer.obj" "/Fe$out" $main /link "/LIBPATH:$dest\lib\amd64" graphics.lib gdiplus.lib gdi32.lib imm32.lib msimg32.lib ole32.lib oleaut32.lib winmm.lib uuid.lib mf.lib mfplat.lib mfreadwrite.lib mfuuid.lib shlwapi.lib propsys.lib
      } else {
        & $gpp -D_FORTIFY_SOURCE=0 "-I$dest\include" $main "$dest\lib\libgraphics.a" -mwindows -static -static-libgcc -static-libstdc++ -lgdiplus -lgdi32 -limm32 -lmsimg32 -lole32 -loleaut32 -lwinmm -luuid -lmf -lmfplat -lmfreadwrite -lmfuuid -lshlwapi -lpropsys -o $out
      }
      if ($LASTEXITCODE -ne 0) { throw "$kind $phase consumer build failed" }
      $env:EGE_HEADLESS = '1'
      $process = Start-Process -FilePath $out -PassThru
      if (!$process.WaitForExit(20000)) { $process.Kill(); [void]$process.WaitForExit(5000); throw "$kind $phase pixel consumer timed out" }
      if ($process.ExitCode -ne 0) { throw "$kind $phase pixel consumer exit $($process.ExitCode)" }
      Write-Host "Native compiled pixel consumer passed: $kind / $phase"
    }
    $oldVersion = if ($OldInstaller) {'25.11.1'} else {'25.11.0'}
    foreach ($kind in @('legacy','v141','vs','mingw')) {
      $dest=Join-Path $fixture $kind
      Seed $old $dest $kind
      if ($kind -eq 'mingw') {
          $targetTriple=(Get-Content "$new\lib\mingw64\compiler-target.txt" -Raw).Trim()
          $version=(Get-Content "$new\lib\mingw64\compiler-version.txt" -Raw).Trim()
          if ((& $gpp -dumpmachine).Trim() -ne $targetTriple -or (& $gpp -dumpfullversion).Trim() -ne $version) { throw 'Host compiler does not match current SDK' }
          $gccRoot="$dest\lib\gcc\$targetTriple\$version"
          New-Item -ItemType Directory -Path $gccRoot -Force | Out-Null
          Copy-Item -LiteralPath (& $gpp -print-libgcc-file-name).Trim() -Destination "$gccRoot\libgcc.a"
      }
      $before=Snapshot $dest
      # Old official 25.11 SDK files copied to isolated IDE-shaped fixture.
      if ($kind -eq 'legacy' -or $kind -eq 'v141') {
        InvokeFixture $dest $kind install $false
        InvokeFixture $dest $kind uninstall $false
        AssertSnapshot $before (Snapshot $dest) 'legacy official 25.11 files'
        Write-Host 'Legacy $kind official old SDK fixture unchanged (install/uninstall blocked).'
        continue
      }
      BuildConsumer $dest $kind $oldVersion
      InvokeFixture $dest $kind uninstall $false
      AssertSnapshot $before (Snapshot $dest) "$kind old-version uninstall refusal"
      InvokeFixture $dest $kind install $true
      BuildConsumer $dest $kind '26.12-upgraded'
      foreach($h in @('ege.h','graphics.h')) {
        if ((Get-FileHash "$dest\include\$h").Hash -ne (Get-FileHash "$new\include\$h").Hash) {throw "Upgrade header mismatch $h"}
      }
      $oldUserHash=(Get-FileHash "$dest\include\ege\unrelated-user.h").Hash
      $oldLibHash=(Get-FileHash "$dest\lib\unrelated-user.a").Hash
      # Same-size modification must also prevent any removal.
      $header="$dest\include\ege.h"
      $original=[IO.File]::ReadAllBytes($header)
      $changed=$original.Clone(); $changed[0]=$changed[0] -bxor 1
      [IO.File]::WriteAllBytes($header,$changed)
      $modified=Snapshot $dest
      InvokeFixture $dest $kind uninstall $false
      AssertSnapshot $modified (Snapshot $dest) "$kind modified file"
      [IO.File]::WriteAllBytes($header,$original)
      InvokeFixture $dest $kind uninstall $true
      if (Test-Path "$dest\include\ege.h") { throw "Uninstall left current header" }
      if ($kind -eq 'vs') {
        foreach($d in @('x86','amd64')) { foreach($f in @('graphics.lib','graphicsd.lib')) { if (Test-Path "$dest\lib\$d\$f") {throw "Uninstall left library $d/$f"} } }
      } elseif (Test-Path "$dest\lib\libgraphics.a") {throw "Uninstall left MinGW lib"}
      if ((Get-FileHash "$dest\include\ege\unrelated-user.h").Hash -ne $oldUserHash -or (Get-FileHash "$dest\lib\unrelated-user.a").Hash -ne $oldLibHash) {throw 'Unrelated file was damaged'}
      InvokeFixture $dest $kind install $true
      BuildConsumer $dest $kind '26.12-restored'
      Write-Host "PASS: $kind official old-version protection, upgrade, modified file refusal, safe uninstall, restore."
    }
} finally {
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
