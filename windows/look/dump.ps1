# What Windows says about the browsers and a few apps, written into files. For GitHub's machines: it opens and closes windows, and sets the browsers up without a welcome page.
param([Parameter(Mandatory)][string]$Look, [Parameter(Mandatory)][string]$Practice, [string]$Out = 'dumps')
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null
$page = 'file:///' + ((Join-Path (Split-Path $Practice) 'page.html') -replace '\\', '/')
foreach ($p in 'Microsoft\Edge', 'Google\Chrome') { New-Item -Force "HKLM:\SOFTWARE\Policies\$p" | Out-Null }
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' HideFirstRunExperience 1 -Type DWord
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Google\Chrome' BrowserSignin 0 -Type DWord
$firefox = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox'
New-Item -Force "$firefox\UserMessaging" | Out-Null
foreach ($n in 'SkipTermsOfUse', 'DontCheckDefaultBrowser', 'DisableTelemetry', 'DisableProfileImport') { Set-ItemProperty $firefox $n 1 -Type DWord }
foreach ($n in 'OverrideFirstRunPage', 'OverridePostUpdatePage') { Set-ItemProperty $firefox $n '' }
Set-ItemProperty "$firefox\UserMessaging" SkipOnboarding 1 -Type DWord

# A machine that has just been set up shows a page about privacy over everything.
Get-Process WWAHost, CloudExperienceHostBroker, UserOOBEBroker -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

function Picture([string]$name) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($b.X, $b.Y, 0, 0, $i.Size)
    $i.Save((Join-Path (Resolve-Path $Out) "$name.png"))
}
function Look([string]$name, [string[]]$what) { & $Look @what 2>&1 | Out-File -Encoding utf8 (Join-Path $Out "$name.txt") }

Look 'windows' @()
Look 'apps' @('--apps')
Picture 'desktop'
Start-Process $Practice; Start-Sleep 4
Look 'practice' @('Practice')
Get-Process Practice -ErrorAction SilentlyContinue | Stop-Process
# A page that takes its time: the first half is there at once, and the rest after a while.
$slow = Start-ThreadJob {
    $l = [System.Net.HttpListener]::new(); $l.Prefixes.Add('http://localhost:8123/'); $l.Start()
    while ($true) {
        $c = $l.GetContext()
        if ($c.Request.Url.AbsolutePath -ne '/slow') { $c.Response.StatusCode = 404; $c.Response.Close(); continue }
        $c.Response.ContentType = 'text/html'; $c.Response.SendChunked = $true
        $b = [Text.Encoding]::UTF8.GetBytes('<!DOCTYPE html><html lang="en"><title>Slow page</title><h1>First half</h1>' + (' ' * 2000))
        $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.OutputStream.Flush()
        Start-Sleep 9
        $b = [Text.Encoding]::UTF8.GetBytes('<p>Second half</p></html>'); $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close()
    }
}
$private = @{ msedge = '--inprivate'; chrome = '--incognito'; firefox = '-private-window' }
$browsers = @{
    msedge  = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", @('--no-first-run', '--new-window'))
    chrome  = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", @('--no-first-run', '--no-default-browser-check', '--hide-crash-restore-bubble', '--new-window'))
    firefox = @("$env:ProgramFiles\Mozilla Firefox\firefox.exe", @('-new-window'))
}
foreach ($n in $browsers.Keys) {
    $exe, $first = $browsers[$n]
    if (-not (Test-Path $exe)) { "$n isn't here"; continue }
    Start-Process $exe ($first + $page); Start-Sleep 12
    Look $n @('--file', "$n.exe", '--page')
    Picture $n
    Look "$n-list" @('--file', "$n.exe", '--page', '--open', 'Colour')
    # A second tab, and a page that asks something.
    Start-Process $exe ($page + '?confirm'); Start-Sleep 5
    Look "$n-confirm" @('--file', "$n.exe", '--page')
    Picture "$n-confirm"
    Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 2
    # Two tabs, of which the second is still loading, and then no more.
    Start-Process $exe ($first + $page); Start-Sleep 6
    Start-Process $exe 'http://localhost:8123/slow'; Start-Sleep 3
    Look "$n-slow" @('--file', "$n.exe", '--page')
    Picture "$n-slow"
    Start-Sleep 9
    Look "$n-done" @('--file', "$n.exe", '--page')
    Start-Process $exe @($private[$n], $page); Start-Sleep 7
    Look "$n-private" @('--file', "$n.exe", '--page')
    Picture "$n-private"
    Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 2
}
foreach ($n in 'notepad', 'calc', 'explorer', 'mspaint') {
    Start-Process $n; Start-Sleep 5
    Look $n @(@{ notepad = 'Notepad'; calc = 'Calculator'; explorer = 'File Explorer'; mspaint = 'Paint' }[$n])
    Picture $n
}
Look 'windows-at-the-end' @()
Get-ChildItem $Out | Format-Table Name, Length
# The page that takes its time still waits for somebody to ask, and would keep this open.
[Environment]::Exit(0)
