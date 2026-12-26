# Visual QA only; real native client-window capture, not whole-desktop screenshots.
param(
 [Parameter(Mandatory=$true)][string]$BinDir,
 [Parameter(Mandatory=$true)][string]$DemoDir,
 [Parameter(Mandatory=$true)][string]$EvidenceDir,
 [string[]]$Only,
 [ValidateRange(1,5)][int]$Repeat=1
)
$ErrorActionPreference='Stop'
if (!$env:GITHUB_ACTIONS -or !$env:RUNNER_TEMP) { throw 'Disposable hosted Windows runner required' }
$bin=(Resolve-Path -LiteralPath $BinDir).Path
$demo=(Resolve-Path -LiteralPath $DemoDir).Path
$out=[IO.Path]::GetFullPath($EvidenceDir)
New-Item -ItemType Directory -Path $out -Force | Out-Null
Remove-Item Env:EGE_HEADLESS -ErrorAction SilentlyContinue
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
$skip=@{
 'camera_base'='Real camera permission/hardware absent; not a fabricated capture'
 'camera_wave'='Real camera permission/hardware absent'
 'graph_star'='Windows screensaver/fullscreen/topmost demo excluded'
 'graph_julia'='Fullscreen fractal with long calculation/interaction excluded from short safe desktop smoke'
 'graph_lines'='Fullscreen borderless animation excluded to preserve isolated desktop'
}
$dynamic=@('graph_5star','graph_ball','graph_boids','graph_catharine','graph_clock','graph_game_of_life','graph_light_pollution','graph_mandelbrot','graph_rotateimage','graph_triangle','graph_wave_net','game_snake','game_tetris','game_type')
$resize=@('graph_5star','graph_clock','graph_function_visualization')
$results=[System.Collections.Generic.List[object]]::new()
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
  return [pscustomobject]@{file=[IO.Path]::GetFileName($png);width=$w;height=$height;colors=$counts.Count;nonDominant=[Math]::Round(100.0*($samples-$dominant)/$samples,3);sampleHash=[Convert]::ToHexString($sha);sha256=(Get-FileHash -LiteralPath $png).Hash}
}
function Key([IntPtr]$h,[int]$vk) {
 [void][NativeDemoQA]::PostMessage($h,0x0100,[IntPtr]$vk,[IntPtr]1)
 [void][NativeDemoQA]::PostMessage($h,0x0101,[IntPtr]$vk,[IntPtr]0xC0000001)
}
$exeNames=@(Get-ChildItem -LiteralPath $bin -Filter '*.exe' -File | Sort-Object Name)
if ($exeNames.Count -lt 30) {throw "Expected compiled demo artifact, only $($exeNames.Count) executables"}
if ($Only) { $exeNames=@($exeNames | Where-Object {$_.BaseName -in $Only}); if($exeNames.Count -ne $Only.Count){throw "Requested demo artifact missing"} }
$exeNames=$exeNames*$Repeat
$attemptIndex=0
foreach($exe in $exeNames) {
 $name=$exe.BaseName
 $attemptIndex++
 $label=if($Repeat -gt 1){"$name-$attemptIndex"}else{$name}
 $r=[ordered]@{name=$label;status='FAIL';reason='';title='';pid=0;windowClass='';frameA=$null;frameB=$null;animationExpected=($name -in $dynamic);animated=$null;resize='not requested';close='not started';closeMs=$null;timeoutState='';exitCode=$null}
 if($skip.ContainsKey($name)){$r.status='SKIP';$r.reason=$skip[$name];$results.Add([pscustomobject]$r);continue}
 $p=$null;$h=[IntPtr]::Zero
 try {
  $p=Start-Process -FilePath $exe.FullName -WorkingDirectory $demo -PassThru
  $r.pid=$p.Id
  $deadline=[DateTime]::UtcNow.AddSeconds(10)
  do {
    $p.Refresh()
    if ($p.HasExited) {throw "Exited before visible client window ($($p.ExitCode))"}
    $win=[NativeDemoQA]::Find($p.Id) | Sort-Object { $_.width*$_.height } -Descending | Select-Object -First 1
    if ($win) {break}
    Start-Sleep -Milliseconds 250
  } while ([DateTime]::UtcNow -lt $deadline)
  if (!$win) {throw 'No visible owned native HWND within 10 sec'}
  $h=$win.hwnd;$r.title=$win.title;$r.windowClass=$win.cls
  [void][NativeDemoQA]::ShowWindow($h,9); [void][NativeDemoQA]::SetForegroundWindow($h)
  Start-Sleep -Milliseconds 1000
  if ($name -eq 'test_input_demo') {
    # This demo intentionally paints nothing before receiving keyboard characters.
    # Send synthetic ASCII to the exact verified owned HWND, not global input.
    foreach($c in 'XEGE 26.12 QA'.ToCharArray()) {
      if (![NativeDemoQA]::PostMessage($h,0x0102,[IntPtr][int]$c,[IntPtr]1)) {throw 'Targeted WM_CHAR failed'}
      Start-Sleep -Milliseconds 30
    }
    Start-Sleep -Milliseconds 800
  }
  $r.frameA=Capture $h "$label-a"
  if($name -eq 'graph_5star' -and $r.frameA.colors -lt 2) {
    # Confirm two genuinely nonblank render frames before calling it animation.
    for($attempt=0;$attempt -lt 3 -and $r.frameA.colors -lt 2;$attempt++) {
      Start-Sleep -Milliseconds 600
      $r.frameA=Capture $h "$label-a"
    }
    if($r.frameA.colors -lt 2) {throw 'First animation frame remained blank'}
  }
  Start-Sleep -Milliseconds 1500
  $r.frameB=Capture $h "$label-b"
  $r.animated=($r.frameA.sampleHash -ne $r.frameB.sampleHash)
  # If intro/loading is blank, allow one bounded extra frame for initial render.
  if ($r.frameB.colors -lt 2 -or $r.frameB.nonDominant -lt 0.05) {
    Start-Sleep -Milliseconds 2000
    $r.frameB=Capture $h "$label-b"
    $r.animated=($r.frameA.sampleHash -ne $r.frameB.sampleHash)
  }
  if ($r.frameB.colors -lt 2 -or $r.frameB.nonDominant -lt 0.05) {throw 'Visible frame is blank or near-uniform'}
  if($name -in $resize) {
    if (([NativeDemoQA]::GetWindowLong($h,-16) -band 0x40000) -eq 0) {$r.resize='SKIP: window does not expose WS_THICKFRAME'}
    else {
      $wr=[NativeDemoQA+Rect]::new();[void][NativeDemoQA]::GetWindowRect($h,[ref]$wr)
      $ok=[NativeDemoQA]::SetWindowPos($h,[IntPtr]::Zero,0,0,($wr.right-$wr.left+40),($wr.bottom-$wr.top+30),0x0002 -bor 0x0004 -bor 0x0010)
      Start-Sleep -Milliseconds 500
      $resized=Capture $h "$label-resized"
      $r.resize=if($ok -and ($resized.width -ne $r.frameB.width -or $resized.height -ne $r.frameB.height) -and $resized.colors -ge 2){"PASS: $($resized.width)x$($resized.height)"}else{"FAIL: resize did not render changed-size client"}
      if ($r.resize -like 'FAIL*') {throw $r.resize}
    }
  }
  # Only send WM_CLOSE to verified owned process window. If a demo ignores it
  # while waiting for keyboard input, send ESC/ENTER to the same window.
  $closeWatch=[Diagnostics.Stopwatch]::StartNew()
  if ([NativeDemoQA]::IsWindow($h)) {[void][NativeDemoQA]::PostMessage($h,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
  if ($Repeat -gt 1) {
    if (!$p.WaitForExit(8000)) {
      $r.closeMs=$closeWatch.ElapsedMilliseconds
      $r.timeoutState="owned HWND exists=$([NativeDemoQA]::IsWindow($h)), visible=$([NativeDemoQA]::IsWindowVisible($h)), process alive=$(!$p.HasExited)"
      throw "Normal WM_CLOSE exceeded 8s; $($r.timeoutState)"
    }
    $r.close='WM_CLOSE'
  } elseif (!$p.WaitForExit(4000)) {
     Write-Host "After WM_CLOSE: owned window exists=$([NativeDemoQA]::IsWindow($h)), visible=$([NativeDemoQA]::IsWindowVisible($h)), process alive=$(!$p.HasExited)"
     if ($name -eq 'graph_5star' -and [NativeDemoQA]::IsWindow($h)) {
       # Normal system close path, still directed to the exact owned HWND.
       [void][NativeDemoQA]::PostMessage($h,0x0112,[IntPtr]0xF060,[IntPtr]0)
       if ($p.WaitForExit(3000)) { $r.close='WM_CLOSE then SC_CLOSE' }
     }
     if (!$p.HasExited) {
     Key $h 27
     if (!$p.WaitForExit(2000)) {Key $h 13;[void][NativeDemoQA]::PostMessage($h,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
     if (!$p.WaitForExit(3000)) {throw 'Window did not exit normally after targeted close/keys'}
     $r.close='targeted close then key'
     }
  } else {$r.close='WM_CLOSE'}
  $r.closeMs=$closeWatch.ElapsedMilliseconds
  $r.exitCode=$p.ExitCode
  if ($p.ExitCode -ne 0) {throw "Demo exit code $($p.ExitCode)"}
  if ($name -eq 'graph_5star' -and !$r.animated) {throw 'Two nonblank star frames did not change'}
  if ($r.animationExpected -and !$r.animated) { $r.reason='Static across 1.5s sample; see full screenshots; may wait for input' }
  else {$r.reason='Visible nonblank pixels and normal exit'}
  $r.status='PASS'
 } catch {
  $r.reason=$_.Exception.Message
 } finally {
  if ($p) {
   $p.Refresh()
   if (!$p.HasExited) {
     if ($h -ne [IntPtr]::Zero -and [NativeDemoQA]::IsWindow($h)) {[void][NativeDemoQA]::PostMessage($h,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
     if (!$p.WaitForExit(2000)) {$p.Kill();[void]$p.WaitForExit(3000);$r.close='forced termination of owned demo'}
   }
   $r.exitCode=$p.ExitCode
  }
  $results.Add([pscustomobject]$r)
  Write-Host "$label $($r.status): $($r.reason); colors=$($r.frameB.colors), animated=$($r.animated), close=$($r.close), closeMs=$($r.closeMs), exit=$($r.exitCode)"
 }
}
# Contact sheet includes all captured client frames, even failed ones.
$available=@($results | Where-Object {$_.frameB})
$cols=4;$cw=320;$ch=250
$rows=[int][Math]::Ceiling($available.Count/$cols)
if ($available.Count -gt 0) {
 $sheet=[Drawing.Bitmap]::new($cols*$cw,$rows*$ch)
 $graphics=[Drawing.Graphics]::FromImage($sheet);$graphics.Clear([Drawing.Color]::FromArgb(30,35,40))
 $font=[Drawing.Font]::new('Segoe UI',10)
 $brush=[Drawing.SolidBrush]::new([Drawing.Color]::White)
 for($i=0;$i -lt $available.Count;$i++) {
   $entry=$available[$i];$x=($i%$cols)*$cw;$y=[int][Math]::Floor($i/$cols)*$ch
   $bmp=[Drawing.Bitmap]::new((Join-Path $out $entry.frameB.file))
   $scale=[Math]::Min(($cw-16)/$bmp.Width,($ch-40)/$bmp.Height)
   $w=[int]($bmp.Width*$scale);$ht=[int]($bmp.Height*$scale)
   $graphics.DrawImage($bmp,$x+[int](($cw-$w)/2),$y+4,$w,$ht)
   $graphics.DrawString("$($entry.name) [$($entry.status)]",$font,$brush,($x+7),($y+$ch-30))
   $bmp.Dispose()
 }
 $sheet.Save((Join-Path $out 'contact-sheet.png'),[Drawing.Imaging.ImageFormat]::Png)
 $graphics.Dispose();$font.Dispose();$brush.Dispose();$sheet.Dispose()
}
$report=[ordered]@{sdk='4ea909f8854cf578e2a4935166f3d1fbe889327c';core=(Get-Content source-commit.txt -Raw).Trim();demoArtifactId=17890322016;demoArtifactZipSha256='c76da62d2fda8ce97da09433e9d4e3fe9e7c46b74a555e5ce853fbafddf1af33';session=$session;total=$results.Count;results=$results}
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'report.json') -Encoding utf8
$results | Select-Object name,status,reason,animated,resize,close,exitCode | Format-Table -AutoSize | Out-String -Width 180 | Write-Host
if ($results | Where-Object status -eq 'FAIL') {throw 'One or more native visual demos failed; inspect report and contact sheet'}
