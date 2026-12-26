# Candidate-only Windows installer smoke. Run only on a disposable hosted runner.
# Never install into a system compiler / real user IDE.
param(
    [Parameter(Mandatory=$true)][string]$Installer,
    [Parameter(Mandatory=$true)][string]$ExpectedVersion,
    [Parameter(Mandatory=$true)][string]$WindowsSdk,
    [Parameter(Mandatory=$true)][string]$OldSdk,
    [Parameter(Mandatory=$true)][string]$MingwGpp,
    [string]$OldInstaller
)
$ErrorActionPreference = "Stop"
if (-not $env:GITHUB_ACTIONS -or -not $env:RUNNER_TEMP) {
    throw "This smoke is restricted to a disposable GitHub Actions runner."
}
$exe = (Resolve-Path -LiteralPath $Installer).Path
$sdk = (Resolve-Path -LiteralPath $WindowsSdk).Path
if ($ExpectedVersion -notmatch '^[0-9][0-9A-Za-z.-]+$' -or
    [IO.Path]::GetFileName($exe) -ne "ege-installer-$ExpectedVersion.exe") {
    throw "Unexpected candidate installer filename or version."
}
Get-FileHash -LiteralPath $exe -Algorithm SHA256 | Format-List

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public static class EgeInstallerWin32Smoke {
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr data);
    delegate bool EnumProc(IntPtr hWnd, IntPtr data);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wp, IntPtr lp);
    public sealed class WindowInfo {
        public IntPtr Handle {get;set;}
        public uint Pid {get;set;}
        public bool Visible {get;set;}
        public string Title {get;set;}
        public string ClassName {get;set;}
    }
    public static WindowInfo[] Windows() {
        var result = new List<WindowInfo>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr ignored) {
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            var title = new StringBuilder(1024);
            var cls = new StringBuilder(256);
            GetWindowText(hWnd,title,title.Capacity);
            GetClassName(hWnd,cls,cls.Capacity);
            result.Add(new WindowInfo { Handle=hWnd, Pid=pid, Visible=IsWindowVisible(hWnd), Title=title.ToString(), ClassName=cls.ToString() });
            return true;
        },IntPtr.Zero);
        return result.ToArray();
    }
}
'@

function Assert-SameFile([string]$Expected, [string]$Actual) {
    if (-not (Test-Path -LiteralPath $Expected -PathType Leaf) -or
        -not (Test-Path -LiteralPath $Actual -PathType Leaf)) {
        throw "Missing expected file: $Expected or $Actual"
    }
    if ((Get-FileHash -LiteralPath $Expected -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $Actual -Algorithm SHA256).Hash) {
        throw "Payload/copy hash mismatch: $Actual"
    }
}

function Assert-InstalledHeaders([string]$Libs, [string]$Destination) {
    foreach ($header in @("ege.h", "graphics.h")) {
        Assert-SameFile (Join-Path "$Libs\include" $header) (Join-Path "$Destination\include" $header)
    }
    $source = Join-Path "$Libs\include" "ege"
    foreach ($header in (Get-ChildItem -LiteralPath $source -File -Recurse)) {
        $relative = $header.FullName.Substring($source.Length).TrimStart('\')
        Assert-SameFile $header.FullName (Join-Path "$Destination\include\ege" $relative)
    }
}

$fixture = Join-Path $env:RUNNER_TEMP ("xege-installer-smoke-" + [guid]::NewGuid().ToString("N"))
New-Item -Path $fixture -ItemType Directory | Out-Null
$process = $null
$child = $null
$unpackRoot = $null
$mainWindow = $null
$launchTemp = Join-Path $fixture "launch"
New-Item -Path $launchTemp -ItemType Directory | Out-Null
# Enable the installer's own diagnostics only inside this invocation's temp root.
New-Item -Path (Join-Path $launchTemp ".ege-debug") -ItemType File | Out-Null
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$seen = @{}
try {
    Write-Host "Runner session: $([System.Diagnostics.Process]::GetCurrentProcess().SessionId); elevated: $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
    $env:TEMP = $launchTemp
    $env:TMP = $launchTemp
    try { $process = Start-Process -FilePath $exe -PassThru }
    finally { $env:TEMP = $oldTemp; $env:TMP = $oldTmp }
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    $visible = $false
    do {
        $process.Refresh()
        if ($process.HasExited) {
            throw "NSIS launcher exited before visible HTA appeared, exit $($process.ExitCode)."
        }
        # Retrieve only mshta candidates and validate the exact argument resolves
        # inside this launch's unique TEMP folder. PID ancestry may vary (UAC).
        $items = Get-CimInstance Win32_Process -Filter "Name='mshta.exe'"
        foreach ($item in $items) {
            $setupMatch = [regex]::Match($item.CommandLine, '(?i)"([^"]+\\installer\\setup\.hta)"')
            if (!$setupMatch.Success) { continue }
            $setup = $setupMatch.Groups[1].Value
            if (!$setup.StartsWith($launchTemp.TrimEnd('\')+'\', [StringComparison]::OrdinalIgnoreCase)) { continue }
            $setup = (Resolve-Path -LiteralPath $setup).Path
            $unpackRoot = Split-Path -Parent (Split-Path -Parent $setup)
            $child = Get-Process -Id $item.ProcessId -ErrorAction SilentlyContinue
            if (!$child -or $child.HasExited) { continue }
            $windows = @([EgeInstallerWin32Smoke]::Windows() | Where-Object { $_.Pid -eq $child.Id })
            $summary = "HTA PID=$($child.Id), parent=$($item.ParentProcessId), session=$($child.SessionId); "+ (($windows | ForEach-Object { "$($_.Handle) visible=$($_.Visible) class=$($_.ClassName) title=$($_.Title)" }) -join " | ")
            if (!$seen.ContainsKey($summary)) { Write-Host $summary; $seen[$summary] = $true }
            $mainWindow = $windows | Where-Object { $_.Visible -and $_.Title -like "*EGE* v$ExpectedVersion*" } | Select-Object -First 1
            if ($mainWindow) {
                Write-Host "Visible candidate HTA window: $($mainWindow.Title)"
                $visible = $true
                break
            }
        }
        if ($visible) { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if (!$visible) {
        Write-Host "Candidate launch temp entries: $((Get-ChildItem -LiteralPath $launchTemp -Force | Select-Object -ExpandProperty Name) -join ', ')"
        throw "No visible versioned installer HWND was observed; interactive smoke NOT passed."
    }

    # The exact launched EXE must have unpacked the pinned Windows SDK.
    $libs = Join-Path $unpackRoot "libs"
    $versionFile = Join-Path $unpackRoot "version.txt"
    if ((Get-Content -LiteralPath $versionFile -Raw) -notmatch ("(?m)^Version:\s*" + [regex]::Escape($ExpectedVersion) + "\s*$")) {
        throw "Unpacked installer version is not the expected candidate."
    }
    $dirNames = @(Get-ChildItem -LiteralPath "$libs\lib" -Directory | Select-Object -ExpandProperty Name)
    if (Compare-Object @("msvc", "mingw64", "codeblocks", "redpanda", "clion") $dirNames) {
        throw "Unexpected library directories in actual unpacked Windows EXE."
    }
    foreach ($sourceFile in (Get-ChildItem -LiteralPath "$libs\include","$libs\lib" -File -Recurse)) {
        $relative = $sourceFile.FullName.Substring($libs.Length).TrimStart('\')
        Assert-SameFile (Join-Path $sdk $relative) $sourceFile.FullName
    }
    $expectedDirs = @("$sdk\include","$sdk\lib\msvc","$sdk\lib\mingw64",
        "$sdk\lib\codeblocks","$sdk\lib\redpanda","$sdk\lib\clion")
    foreach ($sourceFile in (Get-ChildItem -LiteralPath $expectedDirs -File -Recurse)) {
        $relative = $sourceFile.FullName.Substring($sdk.Length).TrimStart('\')
        Assert-SameFile $sourceFile.FullName (Join-Path $libs $relative)
    }

    # Legal redistribution material must match the verified SDK byte-for-byte.
    foreach ($name in @("version.txt","LICENSE","THIRD_PARTY_NOTICES.md","source-commit.txt","source-submodules.txt")) {
        Assert-SameFile (Join-Path $sdk $name) (Join-Path $libs $name)
    }
    foreach ($dir in @("licenses","source")) {
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $sdk $dir) -File -Recurse)) {
            $rel = $f.FullName.Substring($sdk.Length).TrimStart('\')
            Assert-SameFile $f.FullName (Join-Path $libs $rel)
        }
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $libs $dir) -File -Recurse)) {
            $rel = $f.FullName.Substring($libs.Length).TrimStart('\')
            Assert-SameFile (Join-Path $sdk $rel) $f.FullName
        }
    }
    Assert-SameFile "$sdk\source\xege-$ExpectedVersion-source.tar.gz" "$libs\source\xege-$ExpectedVersion-source.tar.gz"
    Write-Host "Complete legal and corresponding-source payload matches SDK."

    # Execute the EXE's actual installer.js in Windows Script Host with real COM
    # filesystem methods, writing only to disposable fake compiler paths.
    # Do not click the GUI's real compiler install buttons.
    $runnerScript = Join-Path $fixture "actual-payload-smoke.js"
    $sourceJs = Get-Content -LiteralPath "$unpackRoot\installer\installer.js" -Raw -Encoding UTF8
    $js = @'
var window = { log: function (message, type) { WScript.Echo(String(message)); } };
var target = WScript.Arguments.Item(0);
var libs = WScript.Arguments.Item(1);
var kind = WScript.Arguments.Item(2);
var ide = {
  type: kind === 'legacy' ? 'devcpp' : kind,
  name: kind === 'mingw' ? 'MinGW-w64 isolated test' : kind === 'vs' ? 'Visual Studio isolated test' : 'Dev-C++ isolated test',
  path: target,
  includePath: target + '\\include',
  libPath: target + '\\lib',
  found: true,
  supported: true
};
if (kind === 'vs') {
  ide.msvcPath = target;
  ide.msvcVersion = String(new ActiveXObject('WScript.Shell').ExpandEnvironmentStrings('%VCToolsVersion%')).replace(/\\+$/, '');
}
var result;
Installer.install([ide], function () {}, function (ok) { result = ok; }, libs);
if (typeof result !== 'boolean') WScript.Quit(2);
WScript.Quit((kind === 'legacy' ? !result : result) ? 0 : 1);
'@
    # UTF-16 with BOM is understood by Windows Script Host JScript.
    ($sourceJs + "`r`n" + $js) | Set-Content -LiteralPath $runnerScript -Encoding Unicode
    $cscript = Join-Path $env:SystemRoot "System32\cscript.exe"
    foreach ($kind in @("mingw","vs","legacy")) {
        $target = Join-Path $fixture $kind
        New-Item -ItemType Directory -Path "$target\include","$target\lib" -Force | Out-Null
        if ($kind -eq "vs") {
            New-Item -ItemType Directory -Path "$target\lib\x86","$target\lib\amd64" | Out-Null
        }
        if ($kind -eq 'mingw') {
            $targetTriple=(Get-Content "$libs\lib\mingw64\compiler-target.txt" -Raw).Trim()
            $version=(Get-Content "$libs\lib\mingw64\compiler-version.txt" -Raw).Trim()
            if ((& $MingwGpp -dumpmachine).Trim() -ne $targetTriple -or (& $MingwGpp -dumpfullversion).Trim() -ne $version) { throw 'Host consumer compiler does not match SDK payload' }
            $gccRoot="$target\lib\gcc\$targetTriple\$version"
            New-Item -ItemType Directory -Path $gccRoot -Force | Out-Null
            Copy-Item -LiteralPath (& $MingwGpp -print-libgcc-file-name).Trim() -Destination "$gccRoot\libgcc.a"
        }
        & $cscript //nologo $runnerScript $target $libs $kind
        if ($LASTEXITCODE -ne 0) { throw "Packaged installer.js copy contract failed: $kind" }
        if ($kind -eq "legacy") {
            if (Get-ChildItem -LiteralPath $target -File -Recurse) {
                throw "Unsupported IDE unexpectedly received files."
            }
        } elseif ($kind -eq "mingw") {
            Assert-InstalledHeaders $libs $target
            Assert-SameFile "$libs\lib\mingw64\libgraphics.a" "$target\lib\libgraphics.a"
        } else {
            Assert-InstalledHeaders $libs $target
            foreach ($filename in @("graphics.lib","graphicsd.lib")) {
                Assert-SameFile "$libs\lib\msvc\x86\$filename" "$target\lib\x86\$filename"
                Assert-SameFile "$libs\lib\msvc\x64\$filename" "$target\lib\amd64\$filename"
            }
        }
        Write-Host "Actual packaged filesystem contract passed: $kind (disposable target only)"
    }

    & (Join-Path $PSScriptRoot 'smoke-upgrade.ps1') -OldSdk $OldSdk -NewSdk $libs -InstallerJs "$unpackRoot\installer\installer.js" -MingwGpp $MingwGpp -OldInstaller $OldInstaller

    & (Join-Path $PSScriptRoot 'smoke-ide-variants.ps1') -NewSdk $libs -InstallerJs "$unpackRoot\installer\installer.js" -MingwGpp $MingwGpp

    # Close the exact candidate's HTA; the NSIS parent must cleanly finish.
    $child.Refresh()
    if ($child.HasExited -or ![EgeInstallerWin32Smoke]::PostMessage($mainWindow.Handle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
        throw "Could not request normal close of exact candidate HTA."
    }
    if (!$child.WaitForExit(10000)) { throw "Candidate HTA did not close within timeout." }
    if (!$process.WaitForExit(10000)) { throw "NSIS launcher did not finish after HTA close." }
    if ($process.ExitCode -ne 0) { throw "NSIS launcher failed: $($process.ExitCode)" }
    if (Test-Path -LiteralPath $unpackRoot) { throw "NSIS temporary extraction was not cleaned." }
    Write-Host "PASS: real versioned HTA launch/close + exact unpacked payload + real filesystem fixture installs; no host IDE changed."
} finally {
    $debugLog = Join-Path $launchTemp "ege_installer_log.txt"
    if (Test-Path -LiteralPath $debugLog) {
        Write-Host "Candidate HTA debug log:"
        Get-Content -LiteralPath $debugLog -Tail 80 | Write-Host
    } else { Write-Host "No candidate HTA debug log was written." }
    # Cleanup only owned processes and disposable fixture; never kill unrelated HTAs.
    if ($child) {
        $child.Refresh()
        if (!$child.HasExited) {
            [void]$child.CloseMainWindow()
            if (!$child.WaitForExit(3000)) { $child.Kill(); [void]$child.WaitForExit(3000) }
        }
    }
    if ($process) {
        $process.Refresh()
        if (!$process.HasExited) {
            if (!$process.WaitForExit(3000)) { $process.Kill(); [void]$process.WaitForExit(3000) }
        }
    }
    Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
}
