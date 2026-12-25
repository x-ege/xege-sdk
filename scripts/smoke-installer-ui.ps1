# Candidate-only Windows installer smoke. Run only on a disposable hosted runner.
# Never install into a system compiler / real user IDE.
param(
    [Parameter(Mandatory=$true)][string]$Installer,
    [Parameter(Mandatory=$true)][string]$ExpectedVersion,
    [Parameter(Mandatory=$true)][string]$WindowsSdk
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
public static class EgeInstallerWin32Smoke {
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsWindowVisible(IntPtr hWnd);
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
try {
    # The manifest requires administrative execution; the hosted runner must
    # already provide it. Do not bypass or interact with an elevation prompt.
    $process = Start-Process -FilePath $exe -PassThru
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    $visible = $false
    do {
        $process.Refresh()
        if ($process.HasExited) {
            throw "NSIS launcher exited before visible HTA appeared."
        }
        # Inspect only the exact candidate's descendant process.
        $item = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($process.Id) AND Name='mshta.exe'" |
            Select-Object -First 1
        if ($item) {
            $child = Get-Process -Id $item.ProcessId -ErrorAction SilentlyContinue
            if ($child) {
                $child.Refresh()
                if (!$child.HasExited -and $child.MainWindowHandle -ne [IntPtr]::Zero -and
                    [EgeInstallerWin32Smoke]::IsWindowVisible($child.MainWindowHandle) -and
                    $child.MainWindowTitle -like "*EGE* v$ExpectedVersion*") {
                    $setupMatch = [regex]::Match($item.CommandLine, '(?i)"([^"]+\\installer\\setup\.hta)"')
                    if (!$setupMatch.Success) {
                        throw "Could not identify exact candidate's extracted HTA."
                    }
                    $setup = (Resolve-Path -LiteralPath $setupMatch.Groups[1].Value).Path
                    $unpackRoot = Split-Path -Parent (Split-Path -Parent $setup)
                    $tempRoots = @([IO.Path]::GetTempPath(), $env:TEMP, $env:TMP) | Where-Object { $_ }
                    $inTemp = $false
                    foreach ($root in $tempRoots) {
                        $absolute = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
                        if ($unpackRoot.StartsWith($absolute, [StringComparison]::OrdinalIgnoreCase)) {
                            $inTemp = $true
                        }
                    }
                    if (!$inTemp) { throw "Refused to examine an HTA outside this runner's temporary roots." }
                    Write-Host "Visible candidate HTA window: $($child.MainWindowTitle)"
                    $visible = $true
                    break
                }
            }
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    if (!$visible) {
        throw "No visible versioned installer HWND was observed; interactive smoke NOT passed."
    }

    # The exact launched EXE must have unpacked the pinned Windows SDK.
    $libs = Join-Path $unpackRoot "libs"
    $versionFile = Join-Path $unpackRoot "version.txt"
    if ((Get-Content -LiteralPath $versionFile -Raw) -notmatch ("(?m)^Version:\s*" + [regex]::Escape($ExpectedVersion) + "\s*$")) {
        throw "Unpacked installer version is not the expected candidate."
    }
    $dirNames = @(Get-ChildItem -LiteralPath "$libs\lib" -Directory | Select-Object -ExpandProperty Name)
    if (Compare-Object @("msvc", "mingw64", "codeblocks", "redpanda") $dirNames) {
        throw "Unexpected library directories in actual unpacked Windows EXE."
    }
    foreach ($sourceFile in (Get-ChildItem -LiteralPath "$libs\include","$libs\lib" -File -Recurse)) {
        $relative = $sourceFile.FullName.Substring($libs.Length).TrimStart('\')
        Assert-SameFile (Join-Path $sdk $relative) $sourceFile.FullName
    }
    $expectedDirs = @("$sdk\include","$sdk\lib\msvc","$sdk\lib\mingw64",
        "$sdk\lib\codeblocks","$sdk\lib\redpanda")
    foreach ($sourceFile in (Get-ChildItem -LiteralPath $expectedDirs -File -Recurse)) {
        $relative = $sourceFile.FullName.Substring($sdk.Length).TrimStart('\')
        Assert-SameFile $sourceFile.FullName (Join-Path $libs $relative)
    }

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
if (kind === 'vs') ide.msvcPath = target;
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

    # Close the exact candidate's HTA; the NSIS parent must cleanly finish.
    $child.Refresh()
    if ($child.HasExited -or !$child.CloseMainWindow()) {
        throw "Could not request normal close of exact candidate HTA."
    }
    if (!$child.WaitForExit(10000)) { throw "Candidate HTA did not close within timeout." }
    if (!$process.WaitForExit(10000)) { throw "NSIS launcher did not finish after HTA close." }
    if ($process.ExitCode -ne 0) { throw "NSIS launcher failed: $($process.ExitCode)" }
    if (Test-Path -LiteralPath $unpackRoot) { throw "NSIS temporary extraction was not cleaned." }
    Write-Host "PASS: real versioned HTA launch/close + exact unpacked payload + real filesystem fixture installs; no host IDE changed."
} finally {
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
