# Sets Understudy up on this PC, for you only. Everything is built here, from this folder.
# Windows doesn't run scripts from a folder without being asked. This asks, and only for this one time:
#   powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Check
#
#   setup.ps1 -Check             what is there, what is missing and what only you can do. Changes nothing
#   setup.ps1                    builds it, installs it and starts it. The same again updates it
#   setup.ps1 -Build             only builds it
#   setup.ps1 -Agents [-Remove]  connects Claude Code, Codex and others on this PC to it, or takes that out again
#   setup.ps1 -Uninstall         removes it, and asks before it deletes anything of yours (-Everything: without asking, -Keep: keeps it)
#
# -NoVoice, with -Check, -Build or alone: without talking. There is no talking on Windows yet, so it changes nothing.
# It is installed into %LOCALAPPDATA%\Programs\Understudy and needs no administrator.
[CmdletBinding(PositionalBinding = $false)]
param(
    [switch]$Check, [switch]$Build, [switch]$NoVoice, [switch]$Agents, [switch]$Remove,
    [switch]$Uninstall, [switch]$Everything, [switch]$Keep, [switch]$Help
)
# This file is plain ASCII, because Windows PowerShell 5.1 takes other letters for something else.
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # with it, Windows PowerShell downloads many times slower
$PSNativeCommandUseErrorActionPreference = $false

$Here = $PSScriptRoot
$Again = 'powershell -ExecutionPolicy Bypass -File windows\setup.ps1' # the whole line, because a Windows that nobody has changed starts no script by its name alone
$Repo = Split-Path -LiteralPath $Here
$IsTest = [bool]($env:UNDERSTUDY_HOME -or $env:UNDERSTUDY_APPS) # then nothing outside these two folders is touched
$Local = [Environment]::GetFolderPath('LocalApplicationData')
$Target = if ($env:UNDERSTUDY_APPS) { Join-Path $env:UNDERSTUDY_APPS 'Understudy' } else { Join-Path $Local 'Programs\Understudy' }
$Data = if ($env:UNDERSTUDY_HOME) { $env:UNDERSTUDY_HOME } else { Join-Path $Local 'Understudy' }
$Program = Join-Path $Target 'understudy.exe'
$App = Join-Path $Target 'app\UnderstudyApp.exe'
$Shortcut = Join-Path ([Environment]::GetFolderPath('Programs', 'DoNotVerify')) 'Understudy.lnk'
$Out = Join-Path $Here 'publish'
$Log = Join-Path $Out 'setup.log'
$OwnSdk = Join-Path $Here '.dotnet'
$NoOwnSdk = if ($Here -match '[\[\]]') { "Microsoft's download can't go into a folder with [ or ] in its name. Move this one, or get it for the whole PC: winget install Microsoft.DotNet.SDK.10" }
$script:Missing = $false

function Stop-Setup([string]$why) { [Console]::Error.WriteLine("Stopped: $why"); exit 1 }
function Write-Line([string]$state, [string]$name, [string]$words) { Write-Host ('{0,-8} {1,-18} {2}' -f $state, $name, $words); if ($state -eq 'missing') { $script:Missing = $true } }
function Test-There([string]$path) { [IO.File]::Exists($path) -or [IO.Directory]::Exists($path) }

# --- What this PC has

function Get-Machine { # the real one, also when this PowerShell is made for another kind of processor
    (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE
}
function Get-Kind { switch (Get-Machine) { 'AMD64' { 'win-x64' } 'ARM64' { 'win-arm64' } default { '' } } }
function Get-FreeSpace { try { [math]::Floor((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Here))).AvailableFreeSpace / 1GB) } catch { $null } }
function Get-Sdk { # the program and its version. Only one that can build for .NET 10
    $places = @(Join-Path $OwnSdk 'dotnet.exe')
    $places += @(Get-Command dotnet.exe -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })
    $places += Join-Path $env:ProgramFiles 'dotnet\dotnet.exe'
    foreach ($p in $places) {
        if (-not [IO.File]::Exists($p)) { continue }
        foreach ($line in @(& $p --list-sdks)) {
            if ($line -match '^((\d+)\.\d+\.\d+) ' -and [int]$Matches[2] -ge 10) { return @{ Path = $p; Version = $Matches[1]; IsOwn = $p.StartsWith($OwnSdk, 'OrdinalIgnoreCase') } }
        }
    }
}
function Get-WebView { # what draws the agents' pages out of sight
    foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node', 'HKLM:\SOFTWARE', 'HKCU:\Software') {
        $v = Get-ItemProperty "$k\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" -ErrorAction SilentlyContinue
        if ($v -and $v.PSObject.Properties['pv'] -and $v.pv -and $v.pv -ne '0.0.0.0') { return $v.pv }
    }
}
function Test-SmartAppControl {
    $v = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue
    [bool]($v -and $v.PSObject.Properties['VerifiedAndReputablePolicyState'] -and $v.VerifiedAndReputablePolicyState -eq 1)
}
function Test-Ours([string]$file) { [IO.File]::Exists($file) -and [Diagnostics.FileVersionInfo]::GetVersionInfo($file).ProductName -eq 'Understudy' }

# Whether the program says yes, without a word of it. Windows PowerShell takes words among the errors for a failure of the script, unless it is told not to.
function Test-Program([string]$word) {
    $ErrorActionPreference = 'Continue'
    & $Program $word 2>&1 | Out-Null
    $LASTEXITCODE -eq 0
}

# The PATH of this user only, with the %names% in it left as they are.
function Get-UserPath {
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    if (-not $k) { return '' }
    try { [string]$k.GetValue('Path', '', 'DoNotExpandEnvironmentNames') } finally { $k.Dispose() }
}
function Set-UserPath([string]$to) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $kind = if ($k.GetValueNames() -contains 'Path') { $k.GetValueKind('Path') } else { 'ExpandString' }
        if ($to) { $k.SetValue('Path', $to, $kind) } else { $k.DeleteValue('Path', $false) }
    } finally { $k.Dispose() }
    [Environment]::SetEnvironmentVariable('UNDERSTUDY_SETUP', $null, 'User') # deletes nothing, and tells Windows that something has changed there
}
function Test-Entry([string]$entry) { [Environment]::ExpandEnvironmentVariables($entry).Trim().Trim('"').TrimEnd('\') -eq $Target }
function Test-InPath { [bool]@((Get-UserPath) -split ';' | Where-Object { Test-Entry $_ }) }

# --- Check

function Show-Check {
    Write-Host 'To build it'
    $build = [Environment]::OSVersion.Version.Build
    if ($build -ge 22000) { Write-Line ok 'Windows 11' "build $build" } else { Write-Line missing 'Windows 11' "this is build $build of Windows. Understudy needs Windows 11" }
    if (Get-Kind) { Write-Line ok Processor (Get-Machine) } else { Write-Line missing Processor "$(Get-Machine). It needs x64 or ARM64" }
    $sdk = Get-Sdk
    if ($sdk) { Write-Line ok '.NET SDK' $(if ($sdk.IsOwn) { "$($sdk.Version), in windows\.dotnet" } else { $sdk.Version }) }
    elseif ($NoOwnSdk) { Write-Line missing '.NET SDK' $NoOwnSdk }
    else { Write-Line later '.NET SDK' 'the setup downloads it from Microsoft into windows\.dotnet, about 300 MB. Nothing else on this PC uses it from there' }
    $free = Get-FreeSpace
    if ($null -eq $free -or $free -ge 4) { Write-Line ok 'Free space' $(if ($null -ne $free) { "$free GB" }) } else { Write-Line missing 'Free space' "$free GB. It needs about 4 GB while it builds" }
    if (Test-SmartAppControl) { Write-Line you 'Smart App Control' "it is on, and it can stop programs that were built on this PC. If Understudy doesn't start, only you can decide about that: Windows Security, App & browser control" }

    Write-Host "`nTalking"
    Write-Line off Voice 'not on Windows yet'

    Write-Host "`nInstalled"
    if (-not (Test-There $Target)) { Write-Line later Understudy "not yet. Run: $Again"; return }
    if (-not (Test-Ours $Program) -or -not (Test-Ours $App)) { Write-Line missing Understudy "$Target isn't complete. Run again: $Again"; return }
    Write-Line ok Understudy "$Target, version $([Diagnostics.FileVersionInfo]::GetVersionInfo($App).FileVersion)"
    if ($IsTest) { Write-Line off Command 'a test copy has none' }
    elseif (Test-InPath) { Write-Line ok Command "understudy$(if (-not (@($env:Path -split ';') | Where-Object { Test-Entry $_ })) { '. Windows that are open already only know it after a restart' })" }
    else { Write-Line later Command "not in your PATH. Run again: $Again" }
    if (Test-Program ping) { Write-Line ok Running 'yes' } else { Write-Line you Running 'no. Open Understudy from the Start menu' }
    if (Get-WebView) { Write-Line ok 'Hidden pages' 'WebView2 is there' } else { Write-Line missing 'Hidden pages' 'agents need the Microsoft Edge WebView2 Runtime for them. It comes with Windows 11 and can be installed again: https://developer.microsoft.com/microsoft-edge/webview2' }
    & $Program agents --check | ForEach-Object { Write-Host $_ }

    Write-Host "`nOnly you can do these"
    if ($IsTest) { Write-Line you 'API key' "not looked at, because this is a test copy" }
    else {
        if (Test-Program has-key) { Write-Line ok 'API key' 'in the Windows Credential Manager' }
        else { Write-Line you 'API key' 'open Understudy, then Settings, and paste it there. You make one at https://platform.claude.com. Without it Understudy only opens sites and apps by name, closes tabs, and sets the volume' }
    }
}

# --- Build

function Format-Arguments([string[]]$all) {
    ($all | ForEach-Object { if ($_ -match '[\s"]' -or $_ -eq '') { '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' } else { $_ } }) -join ' '
}
# Runs something long. What it prints goes to the log, and only what went wrong is shown.
function Invoke-Step([string]$what, [string]$file, [string[]]$with, [hashtable]$set = @{}) {
    Write-Host "$what ..."
    $began = [DateTime]::UtcNow
    $i = New-Object Diagnostics.ProcessStartInfo
    $i.FileName = $file; $i.Arguments = Format-Arguments $with; $i.WorkingDirectory = $Here; $i.UseShellExecute = $false
    $i.RedirectStandardInput = $true; $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true
    $i.StandardOutputEncoding = $i.StandardErrorEncoding = New-Object Text.UTF8Encoding $false
    foreach ($k in $set.Keys) { $i.EnvironmentVariables[$k] = $set[$k] }
    $p = [Diagnostics.Process]::Start($i)
    $p.StandardInput.Close()
    $said = $p.StandardOutput.ReadToEndAsync(); $wrong = $p.StandardError.ReadToEndAsync()
    try { while (-not $p.WaitForExit(500)) { } } finally { if (-not $p.HasExited) { $p.Kill() } } # so that Ctrl+C ends it as well
    [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($said, $wrong), 5000)
    $all = @($said, $wrong | Where-Object { $_.IsCompleted } | ForEach-Object { $_.Result }) -join "`n"
    [IO.File]::AppendAllText($Log, "== $what`r`n$all`r`n")
    if ($p.ExitCode -ne 0) {
        $lines = @($all -split "`r?`n" | Where-Object { $_.Trim() })
        $why = @($lines | Where-Object { $_ -match '\berror\b.*:|^Stopped:' } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
        if (-not $why) { $why = $lines }
        $why | Select-Object -Last 12 | ForEach-Object { [Console]::Error.WriteLine($_.Substring(0, [math]::Min(300, $_.Length))) }
        [Console]::Error.WriteLine("All of it: $Log")
        Stop-Setup "`"$what`" didn't work."
    }
    Write-Host ('  done ({0:0} s)' -f ([DateTime]::UtcNow - $began).TotalSeconds)
}
function Assert-CanBuild {
    $build = [Environment]::OSVersion.Version.Build
    if ($build -lt 22000) { Stop-Setup "this is build $build of Windows. Understudy needs Windows 11." }
    if (-not (Get-Kind)) { Stop-Setup "this PC has a processor of the kind $(Get-Machine). Understudy needs x64 or ARM64." }
    $free = Get-FreeSpace
    if ($null -ne $free -and $free -lt 4) { Stop-Setup "only $free GB are free on this disk. It needs about 4 GB while it builds." }
}
function Install-Sdk {
    if ($NoOwnSdk) { Stop-Setup "the .NET SDK 10 is missing. $NoOwnSdk" }
    Write-Host "The .NET SDK 10 is missing. It builds the programs, and it comes from Microsoft (about 300 MB) into $OwnSdk."
    Write-Host 'Only this folder uses it, and -Uninstall removes it again. If you would rather have it for the whole PC: winget install Microsoft.DotNet.SDK.10'
    $script = Join-Path $Out 'dotnet-install.ps1'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    try { Invoke-WebRequest 'https://dot.net/v1/dotnet-install.ps1' -OutFile $script -UseBasicParsing } catch { Stop-Setup "the .NET SDK couldn't be downloaded: $($_.Exception.Message)" }
    $s = Get-AuthenticodeSignature -LiteralPath $script
    if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') { Stop-Setup "what came from https://dot.net/v1/dotnet-install.ps1 isn't signed by Microsoft, so it wasn't run." }
    Invoke-Step 'Downloading the .NET SDK from Microsoft' (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $script, '-Channel', '10.0', '-Architecture', ((Get-Kind) -replace '^win-', ''), '-InstallDir', $OwnSdk, '-NoPath')
}
function Build-All {
    [void][IO.Directory]::CreateDirectory($Out)
    [IO.File]::WriteAllText($Log, '')
    $sdk = Get-Sdk
    if (-not $sdk) { Install-Sdk; $sdk = Get-Sdk }
    if (-not $sdk) { Stop-Setup "the .NET SDK was downloaded, but it doesn't run. See $Log" }
    $set = @{ DOTNET_CLI_TELEMETRY_OPTOUT = '1'; DOTNET_NOLOGO = '1'; DOTNET_CLI_UI_LANGUAGE = 'en'; DOTNET_CLI_FORCE_UTF8_ENCODING = '1'; MSBUILDDISABLENODEREUSE = '1' }
    # What the SDK of this folder downloads for the build stays with it, and goes with it.
    if ($sdk.IsOwn) { $set.NUGET_PACKAGES = Join-Path $OwnSdk 'packages'; $set.DOTNET_ROOT = $OwnSdk }
    foreach ($part in @{ What = 'the command'; Project = 'command\Understudy.Command.csproj'; To = 'command'; More = '-p:PublishSingleFile=true' }, @{ What = 'the app'; Project = 'app\Understudy.App.csproj'; To = 'app'; More = '-p:PublishReadyToRun=true' }) {
        # Its place is said from the project's folder on, because the SDK fails over a ' in the whole path.
        $to = Join-Path $Out $part.To
        if (-not (Remove-Folder $to)) { Stop-Setup "$to is in use. Close what uses it and run this again." }
        Invoke-Step "Building $($part.What) (the first time a few minutes)" $sdk.Path @('publish', (Join-Path $Here $part.Project), '-c', 'Release', '-r', (Get-Kind), '--self-contained', $part.More, '-p:DebugType=none', '-p:UseSharedCompilation=false', '-nodeReuse:false', '-nologo', '-v', 'minimal', "-p:PublishDir=../publish/$($part.To)/") $set
    }
}

# --- Install

# Its own programs only, and never one that belongs to another copy.
function Get-Running { @(Get-Process -Name UnderstudyApp -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $App } catch { $false } }) }
function Stop-App([string]$otherwise) { # a task that is running isn't ended
    if (Test-Ours $Program) {
        & $Program idle
        if ($LASTEXITCODE -eq 1) { Stop-Setup "Understudy is busy. $otherwise" }
        if ($LASTEXITCODE -ne 0) { Stop-Setup "Understudy runs, but it doesn't answer. Quit it at its sign beside the clock, or end UnderstudyApp in the Task Manager, and run this again." }
        [void](Test-Program quit)
    }
    foreach ($p in Get-Running) { Stop-Process -InputObject $p -Force -ErrorAction SilentlyContinue; [void]$p.WaitForExit(10000) }
}
# An agent that is open keeps the command running, and Windows then doesn't let go of the file. It can be moved all the same, and the agent goes on with it.
function Move-Away([string]$file) {
    if (-not [IO.File]::Exists($file)) { return }
    try { [IO.File]::Delete($file); return } catch { }
    $name = 'understudy-{0}.old' -f [guid]::NewGuid().ToString('N')
    $away = Join-Path ([IO.Path]::GetTempPath()) $name
    try { [IO.File]::Move($file, $away) } catch { }
    # On its way to another drive Windows only copies it, and says nothing when it can't take the old one away. Then it stays in its folder under that name.
    if ([IO.File]::Exists($file)) { try { [IO.File]::Delete($away) } catch { }; [IO.File]::Move($file, (Join-Path (Split-Path -LiteralPath $file) $name)) }
}
function Remove-Folder([string]$folder) { # what has just ended can hold on to a file for a moment
    for ($n = 0; [IO.Directory]::Exists($folder); $n++) {
        try { Remove-Item -LiteralPath $folder -Recurse -Force; return $true } catch { if ($n -ge 20) { return $false }; Start-Sleep -Milliseconds 250 }
    }
    $true
}
function Move-Folder([string]$from, [string]$to) { # what looks for viruses holds new files for a moment
    for ($n = 0; ; $n++) { try { [IO.Directory]::Move($from, $to); return } catch { if ($n -ge 40) { throw }; Start-Sleep -Milliseconds 250 } }
}
function Remove-Old { # what was moved away, once nobody uses it any more. Gives back what is still in use
    foreach ($folder in $Target, [IO.Path]::GetTempPath()) {
        Get-ChildItem -LiteralPath $folder -Filter 'understudy-*.old' -File -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Delete() } catch { }; if ([IO.File]::Exists($_.FullName)) { $_.FullName } }
    }
}

function Install-All {
    if ((Test-There $Program) -and -not (Test-Ours $Program)) { Stop-Setup "$Program is something else, so nothing was put there." }
    Build-All
    Stop-App 'The new version is built. Run this again when its tasks are done.'
    [void][IO.Directory]::CreateDirectory($Target)
    [void]@(Remove-Old)
    $now = Join-Path $Target 'app'; $new = "$now.new"; $old = "$now.old"
    foreach ($f in $new, $old) { if (-not (Remove-Folder $f)) { Stop-Setup "$f is in use. Close what uses it and run this again." } }
    Copy-Item -LiteralPath (Join-Path $Out 'app') -Destination $new -Recurse
    if ([IO.Directory]::Exists($now)) { Move-Folder $now $old }
    try { Move-Folder $new $now } catch { if ([IO.Directory]::Exists($old)) { Move-Folder $old $now }; throw }
    [void](Remove-Folder $old)
    Copy-Item -LiteralPath (Join-Path $Out 'command\understudy.exe') -Destination "$Program.new" -Force
    Move-Away $Program
    [IO.File]::Move("$Program.new", $Program)
    Write-Host "`nUnderstudy is in $Target."
    if ($IsTest) { return } # a test copy isn't started, and is in no menu
    & $Program shortcut
    $path = Get-UserPath
    if (-not (Test-InPath)) { Set-UserPath $(if (-not $path) { $Target } elseif ($path.EndsWith(';')) { "$path$Target;" } else { "$path;$Target" }) }
    $other = Get-Command understudy -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($other -and $other.Path -ne $Program) { Write-Host "Another program is called understudy too, and comes first in the PATH: $($other.Path)" }
    & $Program start
    if ($LASTEXITCODE -ne 0) { Write-Host "It doesn't answer yet. Open Understudy from the Start menu." } else { Write-Host 'It runs: its sign is beside the clock, and Ctrl+Alt+Space opens the box.' }
    if (-not (Test-Program has-key)) { Write-Host 'Now it needs your Anthropic API key: open Understudy from the Start menu, then Settings.' }
    Write-Host "Connect your agents:  $Again -Agents`nWhat else is left:    $Again -Check"
}

# --- Uninstall

function Remove-Things([string]$what, [string[]]$paths) {
    $any = $false
    foreach ($p in $paths) {
        if ([IO.File]::Exists($p)) { try { [IO.File]::Delete($p) } catch { Write-Host "  could not remove $p"; continue }; $any = $true }
        elseif ([IO.Directory]::Exists($p)) { if (Remove-Folder $p) { $any = $true } else { Write-Host "  could not remove all of $p, because something uses it" } }
    }
    if ($any) { Write-Host "  $what" }
}
function Remove-IfEmpty([string]$folder) { if ([IO.Directory]::Exists($folder) -and -not (Get-ChildItem -LiteralPath $folder -Force | Select-Object -First 1)) { [IO.Directory]::Delete($folder) } }

function Uninstall-All {
    if ((Test-There $Program) -and -not (Test-Ours $Program)) { Stop-Setup "$Program is something else, so nothing was removed." }
    $all = [bool]$Everything
    Write-Host "This removes Understudy, its command, its entries in your agents' settings and what was built in $Here."
    if (-not $Everything -and -not $Keep) {
        if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            if ((Read-Host 'Go on? [y/N]') -notlike 'y*') { Stop-Setup 'nothing was removed.' }
            Write-Host 'Your own things are: settings, the list of your tasks, and your API key in the Windows Credential Manager.'
            $all = (Read-Host "Delete those too? This can't be undone. [y/N]") -like 'y*'
        } else { Write-Host "Your settings, tasks and API key stay. To delete them too: $Again -Uninstall -Everything" }
    }
    Stop-App 'Stop its tasks first.'
    if (Test-Ours $Program) { & $Program agents --remove --skills (Join-Path $Repo 'skills') | ForEach-Object { Write-Host $_ } }
    Write-Host 'Removed:'
    if (-not $IsTest) {
        if ($all -and (Test-Ours $Program)) {
            if (Test-Program has-key) { if (Test-Program forget-key) { Write-Host '  the API key in the Windows Credential Manager' } else { Write-Host '  could not remove the API key from the Windows Credential Manager ("Understudy: Anthropic API key")' } }
        }
        elseif ($all) {
            # Without the program, Windows does it. Its command cmdkey says that it has, but the key stays.
            $code = -1
            try { $code = (Add-Type -PassThru -Namespace UnderstudySetup -Name Vault -MemberDefinition '[DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDeleteW(string name, uint type, uint flags); public static int Delete(string name) { return CredDeleteW(name, 1, 0) ? 0 : Marshal.GetLastWin32Error(); }')::Delete('Understudy: Anthropic API key') } catch { }
            # 1168: there is none.
            if ($code -eq 0) { Write-Host '  the API key in the Windows Credential Manager' }
            elseif ($code -ne 1168) { Write-Host '  could not remove the API key from the Windows Credential Manager ("Understudy: Anthropic API key")' }
        }
        Remove-Things 'its entry in the Start menu' @($Shortcut)
        $run = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run', $true)
        if ($run) { try { if ($run.GetValue('Understudy')) { $run.DeleteValue('Understudy', $false); Write-Host '  the start when you sign in' } } finally { $run.Dispose() } }
        if (Test-InPath) { Set-UserPath (@((Get-UserPath) -split ';' | Where-Object { -not (Test-Entry $_) }) -join ';'); Write-Host '  the command from your PATH' }
    }
    if ([IO.Directory]::Exists($Target)) {
        if (Test-There $Program) { Move-Away $Program }
        [void]@(Remove-Old)
        Remove-Things $Target @((Join-Path $Target 'app'), (Join-Path $Target 'app.new'), (Join-Path $Target 'app.old'), "$Program.new")
        Remove-IfEmpty $Target
        if ([IO.Directory]::Exists($Target)) { Write-Host "  not all of $Target`: $((Get-ChildItem -LiteralPath $Target -Force -Name | Select-Object -First 5) -join ' ')" }
    }
    $built = @(Get-ChildItem -LiteralPath $Here -Directory | ForEach-Object { Join-Path $_.FullName 'bin'; Join-Path $_.FullName 'obj' })
    Remove-Things 'what was built' (@($Out) + $built)
    Remove-Things 'the .NET SDK of this folder' @($OwnSdk)
    if ($all) {
        Remove-Things 'settings and tasks' (@('settings.json', 'tasks.json', 'spending.json') | ForEach-Object { Join-Path $Data $_ })
        Get-ChildItem -LiteralPath $Data -Filter '*.json.*.new' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Delete() }
    }
    Remove-Things 'its log, its lock and the folder of its hidden pages' (@('log.txt', 'log.old.txt', 'lock', 'web') | ForEach-Object { Join-Path $Data $_ })
    Remove-IfEmpty $Data
    if ([IO.Directory]::Exists($Data)) { Write-Host "Still there: $Data ($((Get-ChildItem -LiteralPath $Data -Force -Name | Select-Object -First 5) -join ' '))" }
    $used = @(Remove-Old)
    if ($used) { Write-Host "An agent that is open still uses $($used -join ' and '). You can delete that once the agent is closed." }
    Write-Host "This folder is yours to delete: $Repo"
}

# --- Which of it

if ($Help) { Get-Content -LiteralPath $PSCommandPath -TotalCount 12 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { Stop-Setup 'this is for Windows. For a Mac see mac/setup.sh.' }
if (@($Check, $Build, $Agents, $Uninstall | Where-Object { $_ }).Count -gt 1) { Stop-Setup "only one of -Check, -Build, -Agents and -Uninstall at a time. See: $Again -Help" }
if ($Remove -and -not $Agents) { Stop-Setup "-Remove only goes with -Agents. To remove Understudy: $Again -Uninstall" }
if (($Everything -or $Keep) -and -not $Uninstall) { Stop-Setup '-Everything and -Keep only go with -Uninstall.' }
if ($Everything -and $Keep) { Stop-Setup 'use either -Everything or -Keep.' }
if ($NoVoice -and ($Agents -or $Uninstall)) { Stop-Setup '-NoVoice only goes with -Check, -Build or alone.' }

# It is for the user who sits here. A window with administrator rights can belong to somebody else.
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if ((New-Object Security.Principal.WindowsPrincipal $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $mine = [Diagnostics.Process]::GetCurrentProcess().SessionId
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name = 'explorer.exe' AND SessionId = $mine" -ErrorAction SilentlyContinue)) {
        $sid = Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction SilentlyContinue
        if ($sid -and $sid.Sid -and $sid.Sid -ne $me.User.Value) { Stop-Setup 'this window belongs to another user than the one who is signed in. Run this as yourself, not as an administrator.' }
    }
    # 2: they were given to this window only, and the user's other programs don't have them. The app wouldn't answer it. 1: on this PC everything of this user has them.
    $kind = 0
    try { $kind = (Add-Type -PassThru -Namespace UnderstudySetup -Name Token -MemberDefinition '[DllImport("advapi32", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int what, out int value, int size, out int needed); public static int Kind(IntPtr token) { int value, needed; return GetTokenInformation(token, 18, out value, 4, out needed) ? value : 0; }')::Kind($me.Token) } catch { }
    if ($kind -eq 2) { Stop-Setup "this window runs as administrator. Open a normal one, without 'Run as administrator', and run this there. Understudy needs no such rights: it is only installed for you." }
    if (-not $Check) { Write-Host "This window has administrator rights. Understudy doesn't need them: it is only installed for you." }
}

# So that every letter of a path comes out right, also when an agent reads along. The console gets its own way back at the end.
$was = $null
try { $was = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
try {
    if ($Check) { Show-Check; exit [int]$script:Missing }
    elseif ($Build) { Assert-CanBuild; Build-All; Write-Host "`nBuilt: $Out" }
    elseif ($Agents) {
        if (-not (Test-Ours $Program)) { Stop-Setup "Understudy isn't installed yet. First run: $Again" }
        $more = @(if ($Remove) { '--remove' })
        & $Program agents @more --skills (Join-Path $Repo 'skills')
        exit $LASTEXITCODE
    }
    elseif ($Uninstall) { Uninstall-All }
    else { Assert-CanBuild; Install-All }
}
finally { if ($was) { try { [Console]::OutputEncoding = $was } catch { } } }
