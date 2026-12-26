# Candidate-only downstream QA. No external project build scripts are executed.
param([Parameter(Mandatory=$true)][string]$Gpp,[Parameter(Mandatory=$true)][string]$EvidenceDir)
$ErrorActionPreference='Stop'
if (!$env:GITHUB_ACTIONS -or !$env:RUNNER_TEMP) { throw 'Disposable hosted Windows runner required' }
$out=[IO.Path]::GetFullPath($EvidenceDir)
New-Item -ItemType Directory -Path $out -Force | Out-Null
$gpp=(Resolve-Path -LiteralPath $Gpp).Path
$sdk=(Get-Location).Path
$cases=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ecosystem-cases.json') -Raw | ConvertFrom-Json
$work=Join-Path $env:RUNNER_TEMP ('xege-downstream-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
Remove-Item Env:EGE_HEADLESS -ErrorAction SilentlyContinue
$compiler=(& $gpp --version | Select-Object -First 1)
Write-Host "Compiler: $compiler"
if ((& $gpp -dumpfullversion) -ne '16.2.0' -or (& $gpp -dumpmachine) -ne 'x86_64-w64-mingw32') {throw 'Unexpected SDK GCC compiler profile'}
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class NativeDemoQA {
 public delegate bool EnumProc(IntPtr hwnd,IntPtr state);
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left,top,right,bottom; }
 public sealed class Window { public IntPtr hwnd; public int width,height; public string title; public string cls; }
 [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback,IntPtr state);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder sb,int len);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder sb,int len);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int cmd);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint flags);
 [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h,int index);
 [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
 [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h,IntPtr dc);
 [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr dest,int x,int y,int w,int h,IntPtr src,int sx,int sy,uint rop);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint msg,IntPtr wp,IntPtr lp);
 public static Window[] Find(int pid) {
   var windows=new List<Window>();
   EnumWindows(delegate(IntPtr h,IntPtr _) {
     uint p;
     GetWindowThreadProcessId(h,out p);
     if(p!=(uint)pid || !IsWindowVisible(h)) return true;
     Rect r; if(!GetClientRect(h,out r))return true;
     var title=new StringBuilder(1024);GetWindowText(h,title,title.Capacity);
     var cls=new StringBuilder(256);GetClassName(h,cls,cls.Capacity);
     if(r.right-r.left>=80 && r.bottom-r.top>=64)
       windows.Add(new Window {hwnd=h,width=r.right-r.left,height=r.bottom-r.top,title=title.ToString(),cls=cls.ToString()});
     return true;
   },IntPtr.Zero);
   return windows.ToArray();
 }
}
'@
$session=[System.Diagnostics.Process]::GetCurrentProcess().SessionId
Write-Host "Native interactive runner session $session"
if ($session -eq 0) { throw 'Runner is Session 0, not an interactive desktop' }
function Capture([IntPtr]$h,[string]$name) {
  $r=[NativeDemoQA+Rect]::new()
  if (![NativeDemoQA]::GetClientRect($h,[ref]$r)) {throw 'GetClientRect failed'}
  $w=$r.right-$r.left;$height=$r.bottom-$r.top
  if ($w -lt 80 -or $height -lt 64 -or $w -gt 4096 -or $height -gt 2160) {throw "Unexpected visible client dimensions: ${w}x$height"}
  $bitmap=[System.Drawing.Bitmap]::new($w,$height,[System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
  $graphic=[System.Drawing.Graphics]::FromImage($bitmap)
  $dc=[NativeDemoQA]::GetDC($h)
  if ($dc -eq [IntPtr]::Zero) { $graphic.Dispose();$bitmap.Dispose();throw 'GetDC failed' }
  $target=$graphic.GetHdc()
  try {
    if (![NativeDemoQA]::BitBlt($target,0,0,$w,$height,$dc,0,0,0x00CC0020)) {throw 'Client BitBlt failed'}
  } finally {
    $graphic.ReleaseHdc($target); [void][NativeDemoQA]::ReleaseDC($h,$dc)
    $graphic.Dispose()
  }
  # Uniform or near-uniform frames fail the pixel gate. Sample regular grid.
  # Sampling is independent of PNG metadata/hash.
  $counts=@{};$samples=0;$signature=[System.Text.StringBuilder]::new()
  $dx=[Math]::Max(1,[int][Math]::Floor($w/100))
  $dy=[Math]::Max(1,[int][Math]::Floor($height/75))
  for($y=0;$y -lt $height;$y+=$dy) {
    for($x=0;$x -lt $w;$x+=$dx) {
      $color=$bitmap.GetPixel($x,$y).ToArgb() -band 0x00ffffff
      $key=[string]$color
      if (!$counts.ContainsKey($key)) {$counts[$key]=0}
      $counts[$key]++;$samples++
      [void]$signature.Append($key).Append(',')
    }
  }
  $png=Join-Path $out ($name+'.png')
  $bitmap.Save($png,[System.Drawing.Imaging.ImageFormat]::Png);$bitmap.Dispose()
  $dominant=($counts.Values | Measure-Object -Maximum).Maximum
  $sha=[Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($signature.ToString()))
  return [pscustomobject]@{dominantColor=([int]($counts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key);file=[IO.Path]::GetFileName($png);width=$w;height=$height;colors=$counts.Count;nonDominant=[Math]::Round(100.0*($samples-$dominant)/$samples,3);sampleHash=[Convert]::ToHexString($sha);sha256=(Get-FileHash -LiteralPath $png).Hash}
}
function CellInk([string]$file,[int]$idx) {
  $bmp=[Drawing.Bitmap]::new((Join-Path $out $file))
  try {
    if($bmp.Width -lt 750 -or $bmp.Height -lt 500){throw "Visible board too small $($bmp.Width)x$($bmp.Height)"}
    $x=[int](80+($idx%9)*74+18)
    $y=[int](140+[Math]::Floor($idx/9)*74+14)
    if($x+38 -ge $bmp.Width -or $y+46 -ge $bmp.Height){return -1}
    $ink=0
    for($dy=0;$dy -lt 46;$dy+=2){for($dx=0;$dx -lt 38;$dx+=2){
      $c=$bmp.GetPixel($x+$dx,$y+$dy)
      if($c.G -lt 170 -and $c.B -lt 210){$ink++}
    }}
    return $ink
  }finally{$bmp.Dispose()}
}
function Key([IntPtr]$h,[int]$vk) {
 [void][NativeDemoQA]::PostMessage($h,0x0100,[IntPtr]$vk,[IntPtr]1)
 [void][NativeDemoQA]::PostMessage($h,0x0101,[IntPtr]$vk,[IntPtr]0xC0000001)
}
function FindWindow($p,[int]$seconds=10) {
 $deadline=[DateTime]::UtcNow.AddSeconds($seconds)
 do {
  $p.Refresh(); if($p.HasExited){return $null}
  $w=[NativeDemoQA]::Find($p.Id) | Where-Object { $_.cls -eq 'Easy Graphics Engine' } | Sort-Object { $_.width*$_.height } -Descending | Select-Object -First 1
  if($w){return $w}
  Start-Sleep -Milliseconds 100
 }while([DateTime]::UtcNow -lt $deadline)
 return $null
}
function Click([IntPtr]$h,[int]$x,[int]$y,[bool]$right=$false) {
 $pos=[IntPtr](($y -shl 16) -bor ($x -band 0xffff))
 [void][NativeDemoQA]::PostMessage($h,0x0200,[IntPtr]::Zero,$pos)
 if($right){$down=0x0204;$up=0x0205;$flag=2}else{$down=0x0201;$up=0x0202;$flag=1}
 [void][NativeDemoQA]::PostMessage($h,$down,[IntPtr]$flag,$pos)
 Start-Sleep -Milliseconds 50
 [void][NativeDemoQA]::PostMessage($h,$up,[IntPtr]::Zero,$pos)
}
$results=[Collections.Generic.List[object]]::new()
$links=@('graphics','gdiplus','gdi32','imm32','msimg32','ole32','oleaut32','winmm','uuid','mf','mfplat','mfreadwrite','mfuuid','shlwapi','propsys','shell32')|ForEach-Object {"-l$_"}
try {
 foreach($repo in $cases) {
  $src=Join-Path $work $repo.name
  New-Item -ItemType Directory -Path $src | Out-Null
  git -C $src init --quiet
  git -C $src remote add origin "https://github.com/$($repo.owner)/$($repo.name).git"
  # Public pinned source only, no credentials, no checkout hooks or original build scripts.
  git -C $src -c core.hooksPath=NUL -c protocol.version=2 fetch --quiet --depth=1 --filter=blob:none origin $repo.sha
  if($LASTEXITCODE -ne 0){throw "Fetch failed: $($repo.name)"}
  git -C $src sparse-checkout init --no-cone
  $repo.patterns | git -C $src sparse-checkout set --no-cone --stdin
  git -C $src -c core.hooksPath=NUL checkout --quiet --detach FETCH_HEAD
  if((git -C $src rev-parse HEAD) -ne $repo.sha){throw 'Source pin mismatch'}
  if($repo.cmake) {
    # Use the actual proposed tutorial project entry point, not a substitute
    # makefile or direct compiler. All 18 samples must build in both toolchains.
    $cmakeLog=Join-Path $out 'tutorial-CMake-build.log'
    $oldPath=$env:Path
    try {
    $mingwBuild=Join-Path $work 'tutorial-cmake-mingw'
    $msvcBuild=Join-Path $work 'tutorial-cmake-msvc'
    $gccForward=$gpp.Replace('\','/')
    $sdkForward=$sdk.Replace('\','/')
    $ninja=(Join-Path (Split-Path -Parent $gpp) 'ninja.exe').Replace('\','/')
    # Use the actual MSYS2-native toolchain path, as the SDK's green MinGW
    # workflow does. Without DLL/toolchain path the ABI probe can fail.
    $mingwCmake=Join-Path (Split-Path -Parent $gpp) 'cmake.exe'
    if(!(Test-Path $mingwCmake)){throw 'Native MSYS2 CMake missing'}
    $env:Path=(Split-Path -Parent $gpp)+';'+$oldPath
    & $mingwCmake -S $src -B $mingwBuild -G Ninja "-DCMAKE_MAKE_PROGRAM=$ninja" "-DCMAKE_CXX_COMPILER=$gccForward" "-DEGE_SDK_ROOT=$sdkForward" -DCMAKE_BUILD_TYPE=Release 2>&1 | Out-File -Append $cmakeLog
    if($LASTEXITCODE -ne 0){throw 'Tutorial candidate CMake MinGW configure failed'}
    $targetArgs=if($repo.cmakeTarget){@('--target',$repo.cmakeTarget)}else{@()}
    & $mingwCmake --build $mingwBuild --parallel 4 @targetArgs 2>&1 | Out-File -Append $cmakeLog
    if($LASTEXITCODE -ne 0){throw 'Tutorial candidate CMake MinGW build failed'}
    $env:Path=$oldPath
    if(!$repo.cmakeTarget){
    & cmake -S $src -B $msvcBuild -A x64 "-DEGE_SDK_ROOT=$sdkForward" 2>&1 | Out-File -Append $cmakeLog
    if($LASTEXITCODE -ne 0){throw 'Tutorial candidate CMake MSVC configure failed'}
    & cmake --build $msvcBuild --config Release --parallel 4 2>&1 | Out-File -Append $cmakeLog
    if($LASTEXITCODE -ne 0){throw 'Tutorial candidate CMake MSVC build failed'}
    foreach($build in @($mingwBuild,$msvcBuild)){
      $bin=Join-Path $build 'bin\Release'
      if (@(Get-ChildItem -LiteralPath $bin -Filter '*.exe' -File).Count -ne 18) {throw 'Expected all18 real CMake tutorial executables'}
      foreach($file in @('16-image.png','17-image.png')){
        $expected=(Get-FileHash "$src\Getting-started\res\drawable\$file").Hash
        if((Get-FileHash "$bin\res\drawable\$file").Hash -ne $expected){throw 'CMake resource copy mismatch'}
      }
    }
    Write-Host "PASS actual tutorial CMake MinGW and MSVC all 18/18 executables, resource SHA256 match"
    } else { Write-Host "PASS actual CMake target $($repo.cmakeTarget)" }
    } catch {
      foreach($d in @($mingwBuild,$msvcBuild)){
       $conf=Join-Path $d 'CMakeFiles\CMakeConfigureLog.yaml'
       if(Test-Path $conf){Copy-Item $conf (Join-Path $out ("tutorial-"+(Split-Path $d -Leaf)+"-configure.yaml"))}
      }
      $results.Add([pscustomobject]@{name='tutorial-CMake';repo="$($repo.owner)/$($repo.name)";sourceCommit=$repo.sha;status='FAIL';build=$false;reason=$_.Exception.Message})
      Write-Warning $_.Exception.Message
      continue
    } finally {$env:Path=$oldPath}
  }
  foreach($case in $repo.cases) {
   $name=$case.name
   $caseFolder=Join-Path $work ('run-'+$name)
   New-Item -ItemType Directory -Path $caseFolder | Out-Null
   $exe=Join-Path $caseFolder "$name.exe"
   $compileLog=Join-Path $out "$name-build.log"
   $r=[ordered]@{name=$name;repo="$($repo.owner)/$($repo.name)";sourceCommit=$repo.sha;files=$case.sources;status='FAIL';build=$false;frameA=$null;frameB=$null;interaction=$case.interaction;interactionChanged=$null;reason='';title='';close='not started';exitCode=$null;note=$case.note}
   $p=$null;$h=[IntPtr]::Zero
   try {
    if($repo.owner -eq 'wysaid'){
      $nativeBuild=Join-Path $caseFolder 'build'
      $oldPath=$env:Path
      try {
        $env:Path=(Split-Path -Parent $gpp)+';'+$oldPath
        $cmakeExe=Join-Path (Split-Path -Parent $gpp) 'cmake.exe'
        $ninja=(Join-Path (Split-Path -Parent $gpp) 'ninja.exe').Replace('\','/')
        & $cmakeExe -S $src -B $nativeBuild -G Ninja "-DCMAKE_MAKE_PROGRAM=$ninja" "-DCMAKE_CXX_COMPILER=$($gpp.Replace('\','/'))" "-DEGE_SDK_DIR=$($sdk.Replace('\','/'))" -DCMAKE_BUILD_TYPE=Release 2>&1 | Out-File $compileLog
        if($LASTEXITCODE -ne 0){throw 'Exact project CMake configure failed'}
        & $cmakeExe --build $nativeBuild --parallel 4 2>&1 | Out-File -Append $compileLog
        if($LASTEXITCODE -ne 0){throw 'Exact project CMake build failed'}
        $exe=Join-Path $nativeBuild "$name.exe"
        if(!(Test-Path $exe)){throw 'No exact CMake executable'}
        Copy-Item (Join-Path (Split-Path -Parent $gpp) 'libstdc++-6.dll') $nativeBuild
        Copy-Item (Join-Path (Split-Path -Parent $gpp) 'libgcc_s_seh-1.dll') $nativeBuild
        Copy-Item (Join-Path (Split-Path -Parent $gpp) 'libwinpthread-1.dll') $nativeBuild
      } finally {$env:Path=$oldPath}
    }elseif($repo.cmake){
      $bin=Join-Path $mingwBuild 'bin\Release'
      $matches=@(Get-ChildItem -LiteralPath $bin -Filter "*.exe" | Where-Object {$_.Name -match ("^ege_.*"+$case.tutorial+"_")})
      if($matches.Count -ne 1){throw "Cannot identify exact CMake tutorial executable: $name"}
      Copy-Item -LiteralPath $matches[0].FullName -Destination $exe
      "Actual CMake output: $($matches[0].Name)" | Set-Content -LiteralPath $compileLog
    }else{
    $srcFiles=@($case.sources | ForEach-Object { Join-Path $src $_ })
    if($case.resource) {
     $windres=Join-Path (Split-Path -Parent $gpp) 'windres.exe'
     $obj=Join-Path $caseFolder 'icon.o'
     Push-Location $src
     try {& $windres -i $case.resource -o $obj --input-format=rc --output-format=coff 2>&1 | Out-File $compileLog; if($LASTEXITCODE -ne 0){throw 'Resource build failed'}}
     finally{Pop-Location}
    } else {$obj=$null}
    $includeFlags=@("-I$sdk\include")+@($case.includes | Where-Object {$_} | ForEach-Object {"-I$(Join-Path $src $_)"})
    $subsystem=if($case.console){'-mconsole'}else{'-mwindows'}
    $args=@('-std=gnu++17','-O1','-D_FORTIFY_SOURCE=0')+$includeFlags+@('-x','c++')+$srcFiles+@('-x','none')
    if($obj){$args+=@($obj)}
    $args+=@("-L$sdk\lib\mingw64",$subsystem,'-static','-static-libgcc','-static-libstdc++')+$links+@('-o',$exe)
    & $gpp @args 2>&1 | Out-File -Append $compileLog -Encoding utf8
    if($LASTEXITCODE -ne 0){throw "Native GCC build failed ($LASTEXITCODE): see compile log"}
    }
    $r.build=$true
    if($case.rules){
     $testExe=Join-Path $caseFolder 'rules-tests.exe'
     $rules=@('level.cpp','sim.cpp','game.cpp','solver.cpp')|ForEach-Object{Join-Path "$src\src" $_}
     & $gpp -std=c++17 -O1 "-I$src\src" "$src\tests\rules_test.cpp" @rules -static -o $testExe 2>&1 | Out-File -Append $compileLog
     if($LASTEXITCODE -ne 0){throw 'Pushbox rule test compilation failed'}
     & $testExe "$src\levels" 2>&1 | Out-File -Append $compileLog
     if($LASTEXITCODE -ne 0){throw 'Pushbox rule tests failed'}
     Write-Host '3DPushBox rule tests passed'
    }
    # All writable runtime state stays in an isolated per-case folder.
    # Copy only reviewed non-audio data files required by samples.
    if($case.cwd -eq 'Getting-started'){
      Copy-Item -LiteralPath "$src\Getting-started\res" -Destination $caseFolder -Recurse
    }elseif($name -eq '3DPushBox'){
      Copy-Item -LiteralPath "$src\levels" -Destination $caseFolder -Recurse
    }elseif($name -eq 'MineSweep-historical'){
      Copy-Item "$src\resource\*.bmp" $caseFolder
    }
    $p=Start-Process -FilePath $exe -WorkingDirectory $caseFolder -PassThru
    if($case.console) {
      # Only this spawned child has its own console. The helper checks its
      # process list before writing a synthetic key; never touch runner input.
      Start-Sleep -Milliseconds 1500
      & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'owned-console-key.ps1') -TargetPid $p.Id -RunnerPid $PID -VirtualKey 49
      if($LASTEXITCODE -ne 0){throw 'Could not safely provide hybrid app console menu input'}
    }
    $win=FindWindow $p
    if(!$win){throw 'No visible native EGE-owned window'}
    $h=$win.hwnd;$r.title=$win.title
    [void][NativeDemoQA]::ShowWindow($h,9);[void][NativeDemoQA]::SetForegroundWindow($h)
    # Capture early for intentionally short-lived tutorials.
    $sleepMs=if($case.interaction -eq 'tutorial'){350}else{900}
    Start-Sleep -Milliseconds $sleepMs
    $r.frameA=Capture $h "$name-a"
    switch($case.interaction){
      'score' {
       Key $h 51;Start-Sleep -Milliseconds 700
       $current=FindWindow $p 3
       if(!$current){throw 'Board window unavailable'}
       $h=$current.hwnd
       $r.frameA=Capture $h "$name-board-before"
       $cell=[int]($current.height/4)
       Click $h ([int]($cell*.5)) ([int]($cell*1.5))
       Start-Sleep -Milliseconds 400
       $r.frameB=Capture $h "$name-score"
       Start-Sleep -Milliseconds 2300
     }
     'slide' {
       Key $h 51;Start-Sleep -Milliseconds 700
       $current=FindWindow $p 3
       if(!$current){throw 'Board window unavailable'}
       $h=$current.hwnd
       $r.frameA=Capture $h "$name-board-before"
       Key $h 87;Start-Sleep -Milliseconds 350
       Key $h 65;Start-Sleep -Milliseconds 350
       Key $h 83;Start-Sleep -Milliseconds 350
       Key $h 68;Start-Sleep -Milliseconds 350
     }
     'sudoku-hint' {
       $started=[Diagnostics.Stopwatch]::StartNew()
       $chosen=-1
       do {
         $r.frameA=Capture $h "$name-board-before"
         $empty=@();$filled=0
         for($i=0;$i -lt 81;$i++){
           $ink=CellInk $r.frameA.file $i
           if($ink -eq 0){$empty+=$i}elseif($ink -gt 8){$filled++}
         }
         if($empty.Count -ge 15 -and $filled -ge 15){$chosen=$empty[0];break}
         Start-Sleep -Milliseconds 400
       }while($started.Elapsed.TotalSeconds -lt 15)
       if($chosen -lt 0){throw 'Fresh playable board not visible'}
       $r.note="Fresh board wait after first window capture: $($started.ElapsedMilliseconds)ms; cell $chosen"
       $x=[int](80+($chosen%9+0.5)*74)
       $y=[int](140+([Math]::Floor($chosen/9)+0.5)*74)
       Click $h $x $y
       Start-Sleep -Milliseconds 1200
       $selected=Capture $h "$name-selected"
       Key $h 72
       $inputWait=[Diagnostics.Stopwatch]::StartNew()
       do {Start-Sleep -Milliseconds 500;$hint=Capture $h "$name-hint"}while((CellInk $hint.file $chosen) -le 8 -and $inputWait.Elapsed.TotalSeconds -lt 8)
       if((CellInk $hint.file $chosen) -le 8){throw 'Correct hint input did not visibly fill selected blank cell'}
       Key $h 39
       Start-Sleep -Milliseconds 1000
       $persist=Capture $h "$name-persist"
       if((CellInk $persist.file $chosen) -le 8){throw 'Correct input disappeared after moving selection'}
       $r.note+="; H filled selected blank in $($inputWait.ElapsedMilliseconds)ms, persisted after moving selection"
     }
     'mine-menu' {Click $h ([int]($win.width*0.5)) ([int]($win.height*0.27))}
     'mine-run' {Click $h ([int]($win.width*0.45)) ([int]($win.height*0.45))}
     'nonogram' {Key $h 49}
     'maze' {Key $h 69;Start-Sleep -Milliseconds 100;Key $h 13}
     'difficulty3' {Key $h 51}
     'redstone' {[void][NativeDemoQA]::PostMessage($h,0x0102,[IntPtr]51,[IntPtr]1);Start-Sleep -Milliseconds 200;Click $h 80 80 $true}
     'pushbox' {Key $h 13}
     'sudoku' {Click $h ([int]($win.width*0.25)) ([int]($win.height*0.35))}
     'mine-historical' {Click $h ([int]($win.width*0.4)) ([int]($win.height*0.4))}
    }
    $waitMs=if($case.interaction -eq 'tutorial'){400}else{1200}
    Start-Sleep -Milliseconds $waitMs
    if(!$p.HasExited) {
      $current=FindWindow $p 3
      if($current){$h=$current.hwnd;$r.frameB=Capture $h "$name-b"}
    }
    if(!$r.frameB){$r.frameB=$r.frameA}
    $r.interactionChanged=($r.frameA.sampleHash -ne $r.frameB.sampleHash -or $r.frameA.width -ne $r.frameB.width -or $r.frameA.height -ne $r.frameB.height)
    if($case.interaction -eq 'tutorial'){
      $uniform=$case.tutorial -in @(1,2,3,4,5,6,7)
      if(!$uniform -and $r.frameB.colors -lt 2){throw 'Unexpected blank tutorial client'}
      if($uniform -and $case.tutorial -eq 2 -and $r.frameB.dominantColor -ne 16777215){throw 'Expected white background'}
      if($case.tutorial -in @(3,4,5,6,7,13)) {
        if($p.WaitForExit(7000)){$r.close='original timed close';$r.exitCode=$p.ExitCode}
      }
    } else {
      if($r.frameB.colors -lt 2 -or $r.frameB.nonDominant -lt 0.05){throw 'Unexpected blank native client'}
      if($case.interaction -ne 'none' -and !$r.interactionChanged){$r.note="Input supplied, no visible state change proven; visual launch only"}
    }
    if($case.tutorial -eq 15 -and !$p.HasExited){
      # Source ends with getch(); exercise the intended user exit route first.
      Key $h 32
      [void][NativeDemoQA]::PostMessage($h,0x0102,[IntPtr]32,[IntPtr]1)
      if($p.WaitForExit(6000)){$r.close='original getch key exit'}
      else{Write-Host 'Targeted Space did not close; trying normal WM_CLOSE'}
    }
    if(!$p.HasExited) {
      [void][NativeDemoQA]::PostMessage($h,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
      if(!$p.WaitForExit(6000)){
        # Hybrid can return to its own console menu; send exit key 5 only if
        # its distinct console ownership still validates.
        if($case.console){
          & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'owned-console-key.ps1') -TargetPid $p.Id -RunnerPid $PID -VirtualKey 53
          if(!$p.WaitForExit(4000)){throw 'Hybrid GUI/console did not close normally'}
          $r.close='WM_CLOSE then owned console exit key'
        } else {throw "WM_CLOSE timed out; HWND exists=$([NativeDemoQA]::IsWindow($h))"}
      }else{$r.close='WM_CLOSE'}
    }
    $r.exitCode=$p.ExitCode
    if($p.ExitCode -ne 0){throw "Process returned $($p.ExitCode)"}
    $r.status=if($case.interaction -ne 'none' -and $case.interaction -ne 'tutorial' -and !$r.interactionChanged){'VISUAL_ONLY'}else{'PASS'}
    $r.reason='Native source build and actual owned window capture, exited normally'
   } catch {
    $r.reason=$_.Exception.Message
   } finally {
    if($p -and !$p.HasExited){
      if($h -ne [IntPtr]::Zero -and [NativeDemoQA]::IsWindow($h)){[void][NativeDemoQA]::PostMessage($h,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
      if(!$p.WaitForExit(2000)){$p.Kill();[void]$p.WaitForExit(3000);$r.close='forced cleanup of owned test process'}
      $r.exitCode=$p.ExitCode
    }
    $results.Add([pscustomobject]$r)
    Write-Host "$name $($r.status) build=$($r.build) interactionChanged=$($r.interactionChanged) close=$($r.close) reason=$($r.reason)"
    $results | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'partial-report.json') -Encoding utf8
   }
  }
 }
} finally {
 $available=@($results|Where-Object{$_.frameB})
 if($available.Count -gt 0){
   $cols=4;$cw=320;$ch=250;$rows=[int][Math]::Ceiling($available.Count/$cols)
   $sheet=[Drawing.Bitmap]::new($cols*$cw,$rows*$ch)
   $graphics=[Drawing.Graphics]::FromImage($sheet);$graphics.Clear([Drawing.Color]::FromArgb(30,35,40))
   $font=[Drawing.Font]::new('Segoe UI',10);$brush=[Drawing.SolidBrush]::new([Drawing.Color]::White)
   for($i=0;$i -lt $available.Count;$i++){
     $entry=$available[$i];$x=($i%$cols)*$cw;$y=[int][Math]::Floor($i/$cols)*$ch
     $bmp=[Drawing.Bitmap]::new((Join-Path $out $entry.frameB.file))
     $scale=[Math]::Min(($cw-16)/$bmp.Width,($ch-40)/$bmp.Height)
     $w=[int]($bmp.Width*$scale);$ht=[int]($bmp.Height*$scale)
     $graphics.DrawImage($bmp,$x+[int](($cw-$w)/2),$y+4,$w,$ht)
     $graphics.DrawString("$($entry.name) [$($entry.status)]",$font,$brush,($x+7),($y+$ch-30));$bmp.Dispose()
   }
   $sheet.Save((Join-Path $out 'contact-sheet.png'),[Drawing.Imaging.ImageFormat]::Png)
   $graphics.Dispose();$font.Dispose();$brush.Dispose();$sheet.Dispose()
 }
 [ordered]@{sdk='1a12b36cf2eeea819b7705922918a99ea1c9840a';core=(Get-Content source-commit.txt -Raw).Trim();compiler=$compiler;session=$session;results=$results} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'report.json') -Encoding utf8
 Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if($results|Where-Object status -eq 'FAIL'){throw 'Downstream compatibility failures retained in report'}
