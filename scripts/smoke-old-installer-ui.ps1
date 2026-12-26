# Candidate-only Windows installer smoke. Run only on a disposable hosted runner.
# Never install into a system compiler / real user IDE.
param(
    [Parameter(Mandatory=$true)][string]$Installer,
    [Parameter(Mandatory=$true)][string]$ExpectedVersion,
    [Parameter(Mandatory=$true)][string]$OutputSdk
)
$ErrorActionPreference = "Stop"
if (-not $env:GITHUB_ACTIONS -or -not $env:RUNNER_TEMP) {
    throw "This smoke is restricted to a disposable GitHub Actions runner."
}
$exe = (Resolve-Path -LiteralPath $Installer).Path
$sdk = [IO.Path]::GetFullPath($OutputSdk)
if (!$sdk.StartsWith([IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or (Test-Path $sdk)) { throw "Unsafe old SDK output path" }
if ((Get-FileHash $exe -Algorithm SHA256).Hash -ne 'CFDB1E826B8F746DE2D2AE3F3E8FD47FB557B164E6998D59AB6573DCC5749070') { throw 'Official installer digest mismatch' }
if ($ExpectedVersion -ne "25.11.0" -or
    [IO.Path]::GetFileName($exe) -ne "ege-installer-25.11.1.exe") {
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

    # Export exact official old package payload while the original GUI remains open.
    $libs = Join-Path $unpackRoot "libs"
    $versionFile = Join-Path $unpackRoot "version.txt"
    if ((Get-Content -LiteralPath $versionFile -Raw) -notmatch "(?m)^Version:\s*25\.11\.0\s*$") { throw 'Unexpected old package version' }
    Copy-Item -LiteralPath $libs -Destination $sdk -Recurse
    Write-Host "Official 25.11.1 installer payload exported from actual running old EXE."
    # Close the exact candidate's HTA; the NSIS parent must cleanly finish.
    $child.Refresh()
    if ($child.HasExited -or ![EgeInstallerWin32Smoke]::PostMessage($mainWindow.Handle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
        throw "Could not request normal close of exact candidate HTA."
    }
    if (!$child.WaitForExit(10000)) { throw "Candidate HTA did not close within timeout." }
    if (!$process.WaitForExit(10000)) { throw "NSIS launcher did not finish after HTA close." }
    if ($process.ExitCode -ne 0) { throw "NSIS launcher failed: $($process.ExitCode)" }
    if (Test-Path -LiteralPath $unpackRoot) { throw "NSIS temporary extraction was not cleaned." }
    Write-Host "PASS: official old 25.11.1 EXE real GUI launch/close and exact payload export; no host IDE changed."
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
