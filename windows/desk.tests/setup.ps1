# Goes the whole way of setup.ps1 from a fresh copy of the repo in a folder with an awkward name: check, install, use, connect made-up agents, update, remove, and nothing may be left.
# For a machine that is thrown away afterwards, such as GitHub's, because it really installs.
#   setup.ps1 -With powershell          as people have it, with Windows PowerShell 5.1
#   setup.ps1 -With pwsh -IsBare        with PowerShell 7, without a .NET SDK on the PC, and into folders of its own
param([string]$With = 'powershell', [switch]$IsBare, [string]$Pictures = 'pictures')
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if (-not $env:GITHUB_ACTIONS) { throw 'This installs and removes programs, so it only runs on a machine of GitHub.' }
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Force $Pictures | Out-Null
$Pictures = (Resolve-Path $Pictures).Path

$place = Join-Path $env:RUNNER_TEMP ("Ünder study's 日本" + $(if (-not $IsBare) { ' [1]' })) # Microsoft's script for the SDK can't go into one with brackets
New-Item -ItemType Directory $place | Out-Null
git clone -q "$env:GITHUB_WORKSPACE" (Join-Path $place 'understudy')
$repo = Join-Path $place 'understudy'
$script = Join-Path $repo 'windows/setup.ps1'
$local = [Environment]::GetFolderPath('LocalApplicationData')
if ($IsBare) {
    $env:UNDERSTUDY_APPS = Join-Path $place 'apps'; $env:UNDERSTUDY_HOME = Join-Path $place 'data'
    # For the agents' settings. A test copy looks for them where these say.
    $env:USERPROFILE = Join-Path $place 'home'; $env:APPDATA = Join-Path $place 'home/AppData/Roaming'
    New-Item -ItemType Directory $env:APPDATA | Out-Null
    # As on a PC where nobody has built anything yet.
    $env:Path = (($env:Path -split ';') | Where-Object { -not (Test-Path (Join-Path $_ 'dotnet.exe')) }) -join ';'
    if (Test-Path "$env:ProgramFiles\dotnet") { Rename-Item "$env:ProgramFiles\dotnet" 'dotnet-away' }
    $env:DOTNET_ROOT = ''
}
$target = if ($IsBare) { Join-Path $env:UNDERSTUDY_APPS 'Understudy' } else { Join-Path $local 'Programs\Understudy' }
$data = if ($IsBare) { $env:UNDERSTUDY_HOME } else { Join-Path $local 'Understudy' }
$program = Join-Path $target 'understudy.exe'
$link = Join-Path ([Environment]::GetFolderPath('Programs', 'DoNotVerify')) 'Understudy.lnk'
function Get-RawPath { (Get-Item 'HKCU:\Environment').GetValue('Path', '', 'DoNotExpandEnvironmentNames') }

function Setup([int]$wanted, [string[]]$switches) {
    Write-Host "`n> setup.ps1 $switches" -ForegroundColor Cyan
    $all = [Collections.Generic.List[string]]::new()
    # Nobody is there to answer a question, and it has to notice that.
    '' | & $With -NoProfile -ExecutionPolicy Bypass -File $script @switches 2>&1 | ForEach-Object { $all.Add("$_"); Write-Host "$_" }
    $code = $LASTEXITCODE
    $script:said = $all -join "`n"
    if ($code -ne $wanted) { throw "it ended with $code instead of $wanted" }
}
function Has([string]$pattern) { if ($said -notmatch "(?m)$pattern") { throw "it doesn't say: $pattern" } }
function Expect([bool]$is, [string]$what) { if (-not $is) { throw "wrong: $what" } }
function Shot([string]$name) {
    # A machine that has just been set up shows a page about privacy over everything.
    Get-Process WWAHost, CloudExperienceHostBroker, UserOOBEBroker -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 2
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    [System.Drawing.Graphics]::FromImage($i).CopyFromScreen($b.X, $b.Y, 0, 0, $i.Size)
    $i.Save((Join-Path $Pictures "$name.png"))
}

# Agents that somebody has here, with settings of their own.
$settings = @{
    '.codex/config.toml' = "model = `"x`"`r`n`r`n[mcp_servers.other]`r`ncommand = `"y`"`r`n"
    'AppData/Roaming/Code/User/mcp.json' = "{`n`t// mine`n`t`"servers`": {`n`t`t`"other`": { `"url`": `"https://example.com//x`" } // keep`n`t}`n}`n"
    '.config/opencode/opencode.json' = "{ `"theme`": `"größe`", `"mcp`": { `"other`": { `"type`": `"remote`", `"url`": `"https://example.com`" } } }`n"
}
foreach ($f in $settings.Keys) { $to = Join-Path $env:USERPROFILE $f; New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null; [IO.File]::WriteAllText($to, $settings[$f]) }
foreach ($d in '.cursor', '.gemini/config') { New-Item -ItemType Directory -Force (Join-Path $env:USERPROFILE $d) | Out-Null }
$path = Get-RawPath

Setup 0 '-Check'; Has '^later +Understudy +not yet'
if ($IsBare) { Has '^later +\.NET SDK' } else { Has '^ok +\.NET SDK' }
Expect (-not (Test-Path -LiteralPath $target) -and -not (Test-Path -LiteralPath (Join-Path $repo 'windows/publish'))) 'the check has changed something'
if ($IsBare) {
    # In a folder where Microsoft's download can't go, it says so before it has got anything.
    $was = $script; $odd = Join-Path $place 'a [1]'
    git clone -q $repo $odd
    $script = Join-Path $odd 'windows/setup.ps1'
    Setup 1 @(); Has '^Stopped: .*winget install Microsoft\.DotNet\.SDK'
    Expect (-not (Test-Path -LiteralPath (Join-Path $odd 'windows/.dotnet'))) 'it has begun with the download'
    Remove-Item -LiteralPath $odd -Recurse -Force
    $script = $was
}
Setup 1 '-Bogus'
Setup 1 '-Check', '-Agents'; Has '^Stopped: only one of'
Setup 1 '-Agents'; Has "^Stopped: Understudy isn't installed yet"

Setup 0 @()
Expect (Test-Path -LiteralPath $program) 'the command is missing'
if ($IsBare) {
    Has 'The \.NET SDK 10 is missing'
    Expect ((Get-RawPath) -eq $path -and -not (Test-Path -LiteralPath $link)) 'a test copy has touched the PC'
    & $program start
} else {
    Has '^It runs'; Has 'needs your Anthropic API key'
    Expect (((Get-RawPath) -split ';') -contains $target) 'the PATH'
    Expect ((Get-Item 'HKCU:\Environment').GetValueKind('Path') -eq 'ExpandString' -or $path) 'the kind of the PATH'
    # From the Start menu its window opens.
    Start-Process -FilePath $link
    Start-Sleep 5
    Shot 'installed'
}
& $program ping
Expect ($LASTEXITCODE -eq 0) 'it does not run'

Setup 0 '-Agents'; foreach ($a in 'Codex', 'Antigravity', 'Cursor', 'VS Code', 'OpenCode') { Has "^ok +$a +connected" }
Setup 0 '-Agents'; Has '^ok +Cursor +was connected already'
$skill = Get-Item -LiteralPath (Join-Path $env:USERPROFILE '.agents/skills/understudy')
Expect ($skill.LinkType -eq 'Junction' -and (Test-Path -LiteralPath (Join-Path $skill.FullName 'SKILL.md'))) 'the skill'
Setup 0 '-Check'; Has '^ok +Understudy'; Has '^ok +Running'; Has '^ok +Agents +.*Codex.*Cursor'
if (-not $IsBare) { Has '^ok +Command'; Has '^you +API key' }

# What was written for Cursor starts, and goes on through an update.
$entry = (Get-Content -Raw -LiteralPath (Join-Path $env:USERPROFILE '.cursor/mcp.json') | ConvertFrom-Json).mcpServers.understudy
$i = [Diagnostics.ProcessStartInfo]::new($entry.command, [string[]]$entry.args)
$i.RedirectStandardInput = $i.RedirectStandardOutput = $true
$agent = [Diagnostics.Process]::Start($i)
function Ask([string]$json) { $agent.StandardInput.WriteLine($json); $agent.StandardInput.Flush(); $r = $agent.StandardOutput.ReadLineAsync(); if (-not $r.Wait(60000)) { throw 'the tools do not answer' }; $r.Result }
Expect ((Ask '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"cursor","version":"1"}}}') -match '"understudy"') 'initialize'
Expect ((Ask '{"jsonrpc":"2.0","id":2,"method":"tools/list"}') -match 'queue_task') 'tools/list'
Expect ((Ask '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"queue_task","arguments":{"task":"look at the weather","where":"web"}}}') -match 'your turn') 'queue_task'
# Not while somebody's task is going on.
Setup 1 @(); Has '^Stopped: Understudy is busy'
Expect ((Ask '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"finish_task","arguments":{"result":"done"}}}') -match 'off the list') 'finish_task'
Setup 0 @()
if ($IsBare) { & $program start }
Expect ((Ask '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"task_status","arguments":{}}}') -match '"result"') 'after the update'

Setup 0 '-Agents', '-Remove'; Has '^ok +Codex +taken out$'
foreach ($f in $settings.Keys) { Expect ([IO.File]::ReadAllText((Join-Path $env:USERPROFILE $f)) -eq $settings[$f]) "$f isn't as it was" }
$key = 'Understudy: Anthropic API key'
Add-Type -Namespace Test -Name Vault -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct Entry { public uint Flags, Type; public string Name, Comment; public long Written; public uint Size; public IntPtr Blob; public uint Persist, Count; public IntPtr Attributes; public string Alias, User; }
[DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredWriteW(ref Entry e, uint flags);
[DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredReadW(string name, uint type, uint flags, out IntPtr e);
public static bool Write(string name, string text) { var e = new Entry { Type = 1, Name = name, User = "x", Persist = 2, Size = (uint)text.Length * 2, Blob = Marshal.StringToHGlobalUni(text) }; return CredWriteW(ref e, 0); }
public static bool Has(string name) { IntPtr e; return CredReadW(name, 1, 0, out e); }
'@
if (-not $IsBare) { Expect ([Test.Vault]::Write($key, 'a-test')) 'no key could be saved'; cmdkey /list | Select-String 'Target|Anthropic' | ForEach-Object { Write-Host "$_" } }
Setup 0 '-Uninstall'; Has '^Removed:'; Has 'your PATH|test|what was built'
# The agent still runs, with the command as it was before the update.
Has '^An agent that is open still uses .*understudy-\w+\.old'
Expect (Test-Path -LiteralPath (Join-Path $data 'tasks.json')) 'their tasks are gone, and nobody said so'
if (-not $IsBare) { Expect ([Test.Vault]::Has($key)) 'their key is gone, and nobody said so' }
$agent.StandardInput.Close()
[void]$agent.WaitForExit(10000)
Setup 0 '-Uninstall', '-Everything'
if (-not $IsBare) { Has '^  the API key'; Expect (-not [Test.Vault]::Has($key)) 'the key is still there' }
Expect (-not (Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Filter 'understudy-*.old')) 'what was moved away is still there'
foreach ($x in $target, $data, (Join-Path $repo 'windows/publish'), (Join-Path $repo 'windows/.dotnet'), (Join-Path $repo 'windows/core/obj')) { Expect (-not (Test-Path -LiteralPath $x)) "$x is still there: $(Get-ChildItem -LiteralPath $x -Recurse -Name -ErrorAction SilentlyContinue | Select-Object -First 10)" }
if (-not $IsBare) { Expect (-not (Test-Path -LiteralPath $link) -and (Get-RawPath) -eq $path) "the Start menu or the PATH: $(Get-RawPath) instead of $path" }
$left = @('.codex', '.cursor', '.gemini', '.agents', '.claude', '.config', 'AppData/Roaming/Code' | ForEach-Object { Get-ChildItem -LiteralPath (Join-Path $env:USERPROFILE $_) -Force -Recurse -ErrorAction SilentlyContinue } | Where-Object { $_.Name -like '*understudy*' })
Expect (-not $left) "left: $left"
Expect (-not (git -C $repo status --porcelain)) "the repo isn't as it was: $(git -C $repo status --porcelain)"
Write-Host "`nAll of it works."
