# Verify installer-owned IDE paths and real copied Code::Blocks project compilation.
# Uses native hosted Windows compiler; does not install or claim an actual IDE/plugin.
param(
 [Parameter(Mandatory=$true)][string]$NewSdk,
 [Parameter(Mandatory=$true)][string]$InstallerJs,
 [Parameter(Mandatory=$true)][string]$MingwGpp
)
$ErrorActionPreference='Stop'
if (!$env:GITHUB_ACTIONS -or !$env:RUNNER_TEMP) {throw 'Hosted runner required'}
$sdk=(Resolve-Path -LiteralPath $NewSdk).Path
$js=(Resolve-Path -LiteralPath $InstallerJs).Path
$gpp=(Resolve-Path -LiteralPath $MingwGpp).Path
$root=Join-Path $env:RUNNER_TEMP ("xege-ide-contract-"+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$oldAppData=$env:APPDATA
$oldLocalAppData=$env:LOCALAPPDATA
try {
 $app=Join-Path $root 'appdata'
 $local=Join-Path $root 'localappdata'
 New-Item -ItemType Directory -Path $app,$local | Out-Null
 $runner=Join-Path $root 'install.js'
 $body=@'
var window={log:function(message){WScript.Echo(message);}};
var args=WScript.Arguments, dest=args.Item(0), compiler=args.Item(1), kind=args.Item(2), libs=args.Item(3);
var location={pathname:"/"+args.Item(4).replace(/\\/g,"/")};
var ide={path:dest, type:kind, found:true, supported:true, name:kind,
 includePath:compiler+"\\include", libPath:compiler+"\\lib",
 supportsWizard:kind==="codeblocks"};
var result;
Installer.install([ide],function(){},function(ok,m){result=ok; WScript.Echo(m);},libs);
WScript.Quit(result===true?0:result===false?1:2);
'@
 ((Get-Content -LiteralPath $js -Encoding UTF8 -Raw)+"`r`n"+$body) | Set-Content -LiteralPath $runner -Encoding Unicode
 $cscript=Join-Path $env:SystemRoot 'System32\cscript.exe'
 $main=Join-Path $root 'consumer.cpp'
 @'
#include <graphics.h>
int main() {
  PIMAGE p=newimage(64,64);
  if(!p) return 1;
  putpixel(2,3,RED,p);
  bool ok=getpixel(2,3,p)==RED;
  delimage(p);
  return ok?0:2;
}
'@ | Set-Content -LiteralPath $main -Encoding ascii
 $env:APPDATA=$app
 $env:LOCALAPPDATA=$local
 & $gpp --version | Select-Object -First 1 | Write-Host
 $versions=@{'redpanda'='11.4.0';'clion'='13.1.0';'codeblocks'='14.2.0'}
 $paths=@{'redpanda'='MinGW64';'clion'='bin\mingw';'codeblocks'='MinGW'}
 function Hash([string]$f) { (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash }
 function InvokeFixture([string]$dest,[string]$compiler,[string]$kind,[bool]$expected) {
   & $cscript //nologo $runner $dest $compiler $kind $sdk $js
   if ($LASTEXITCODE -ne $(if($expected){0}else{1})) {throw "$kind installer contract failed: $LASTEXITCODE"}
 }
 function Build([string]$compiler,[string]$src,[string]$out,[string[]]$flags,[string[]]$libs) {
   & $gpp "-I$compiler\include" $src "-L$compiler\lib" @flags @libs -o $out
   if ($LASTEXITCODE -ne 0) {throw "Native compile failed: $out"}
 }
 function RunPixel([string]$out) {
   $env:EGE_HEADLESS='1'
   $p=Start-Process -FilePath $out -PassThru
   if (!$p.WaitForExit(20000)) {$p.Kill(); throw 'Pixel consumer timed out'}
   if ($p.ExitCode -ne 0) {throw "Pixel consumer exit $($p.ExitCode)"}
 }
 $nativeLibs=@('graphics','gdiplus','gdi32','imm32','msimg32','ole32','oleaut32','winmm','uuid','mf','mfplat','mfreadwrite','mfuuid','shlwapi','propsys') | ForEach-Object {"-l$_"}
 foreach($kind in @('redpanda','clion','codeblocks')) {
   $dest=Join-Path $root $kind
   $compiler=Join-Path $dest $paths[$kind]
   New-Item -ItemType Directory -Path "$compiler\include","$compiler\lib" -Force | Out-Null
   # Actual old toolchain layout (fixture only), wrong target must not receive files.
   $wrong="$compiler\lib\gcc\x86_64-w64-mingw32\99.0.0"
   New-Item -ItemType Directory -Path $wrong -Force | Out-Null
   InvokeFixture $dest $compiler $kind $false
   if (Get-ChildItem -LiteralPath "$compiler\include","$compiler\lib" -File -Recurse) {throw "Wrong compiler received files: $kind"}
   Remove-Item -LiteralPath $wrong
   New-Item -ItemType Directory -Path "$compiler\lib\gcc\x86_64-w64-mingw32\$($versions[$kind])" -Force | Out-Null
   if($kind -eq 'codeblocks') {
     $templates="$dest\share\CodeBlocks\templates"
     New-Item -ItemType Directory -Path "$templates\wizard" -Force | Out-Null
     @'
function RegisterWizards()
{
  RegisterWizard(wizProject, _T("existing"), _T("Existing"), _T("Other"));
}
'@ | Set-Content -LiteralPath "$templates\wizard\config.script" -Encoding ascii
     $configHash=Hash "$templates\wizard\config.script"
   }
   InvokeFixture $dest $compiler $kind $true
   if ((Hash "$sdk\lib\$kind\libgraphics.a") -ne (Hash "$compiler\lib\libgraphics.a")) {throw "Incorrect mapped archive: $kind"}
   if ((Hash "$sdk\include\ege.h") -ne (Hash "$compiler\include\ege.h")) {throw "Incorrect installed header: $kind"}
   $out=Join-Path $root "$kind.exe"
   Build $compiler $main $out @('-m64','-mwindows','-static','-static-libgcc','-static-libstdc++') $nativeLibs
   RunPixel $out
   Write-Host "PASS $kind dedicated payload mapping and actual native compiler pixel consumer (hosted GNU version shown above)."
   if($kind -eq 'codeblocks') {
     $userTemplate="$app\CodeBlocks\UserTemplates\EGE_Project"
     if ((Hash "$templates\wizard\config.script.ege-backup") -ne $configHash) {throw 'CodeBlocks initial config backup mismatch'}
     if ((Get-Content -LiteralPath "$templates\wizard\config.script" -Raw) -notmatch '\[EGE-INSTALLER\]') {throw 'Wizard registration missing'}
     $assetRoot=Join-Path (Split-Path -Parent (Split-Path -Parent $js)) 'assets\templates\codeblocks'
     foreach($file in @('EGE_Project.cbp','main.cpp')) {
       if ((Hash "$assetRoot\$file") -ne (Hash "$userTemplate\$file")) {throw 'Installed CodeBlocks project template mismatch'}
     }
     if ((Hash "$assetRoot\main.cpp") -ne (Hash "$templates\wizard\ege\files\main.cpp")) {throw 'Installed wizard source mismatch'}
     if ((Hash "$assetRoot\wizard\wizard.script") -ne (Hash "$templates\wizard\ege\wizard.script")) {throw 'Installed wizard mismatch'}
     [xml]$cbp=Get-Content -LiteralPath "$userTemplate\EGE_Project.cbp" -Raw
     $project=$cbp.CodeBlocks_project_file.Project
     $flags=@($project.Compiler.Add | ForEach-Object {$_.option}) + @($project.Linker.Add | Where-Object option | ForEach-Object {$_.option})
     $link=@($project.Linker.Add | Where-Object library | ForEach-Object {"-l$($_.library)"})
     if (!$flags -or !$link) {throw 'Template flags or libraries missing'}
     $src=Join-Path $userTemplate $project.Unit.filename
     $out=Join-Path $root 'codeblocks-template.exe'
     Build $compiler $src $out $flags $link
     Remove-Item Env:EGE_HEADLESS -ErrorAction SilentlyContinue
     $p=Start-Process -FilePath $out -PassThru
     try {
       $deadline=[DateTime]::UtcNow.AddSeconds(15)
       do {
         $p.Refresh()
         if ($p.HasExited) {throw 'Template exited before visible window'}
         if ($p.MainWindowHandle -ne [IntPtr]::Zero -and $p.MainWindowTitle -like '*EGE Graphics - Hello World*') {break}
         Start-Sleep -Milliseconds 250
       } while([DateTime]::UtcNow -lt $deadline)
       if ($p.MainWindowHandle -eq [IntPtr]::Zero -or $p.MainWindowTitle -notlike '*EGE Graphics - Hello World*') {throw 'Template real native GUI window was not observed'}
       Write-Host "PASS actual CodeBlocks installed template compiled using its own XML flags and showed native HWND: $($p.MainWindowTitle)"
       if (!$p.CloseMainWindow() -or !$p.WaitForExit(10000)) {throw 'Template window did not close normally'}
       if ($p.ExitCode -ne 0) {throw "Template close exit $($p.ExitCode)"}
     } finally { if (!$p.HasExited) {$p.Kill(); [void]$p.WaitForExit(3000)} }
   }
 }
} finally {
 $env:APPDATA=$oldAppData
 $env:LOCALAPPDATA=$oldLocalAppData
 Remove-Item -LiteralPath $root -Recurse -Force
}
