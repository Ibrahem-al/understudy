# For a machine that is thrown away afterwards, such as GitHub's: https://practice.example and https://other.example lead to this machine, and its browsers trust them and start without a welcome.
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'This changes the names and certificates of the whole machine, so it only runs on a machine of GitHub.' }
$ca = New-SelfSignedCertificate -Type Custom -Subject 'CN=Understudy practice' -KeyUsage CertSign, DigitalSignature -KeyExportPolicy NonExportable -TextExtension '2.5.29.19={critical}{text}ca=1' -CertStoreLocation Cert:\LocalMachine\My
New-SelfSignedCertificate -Type SSLServerAuthentication -DnsName practice.example, other.example -Signer $ca -FriendlyName 'Understudy practice site' -CertStoreLocation Cert:\LocalMachine\My | Out-Null
$to = New-Object System.Security.Cryptography.X509Certificates.X509Store 'Root', 'LocalMachine'
$to.Open('ReadWrite'); $to.Add((New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 (, $ca.RawData))); $to.Close()
Add-Content -Path "$env:SystemRoot\System32\drivers\etc\hosts" -Value "`r`n127.0.0.1 practice.example other.example" -Encoding ASCII

foreach ($p in 'Microsoft\Edge', 'Google\Chrome') { New-Item -Force "HKLM:\SOFTWARE\Policies\$p" | Out-Null }
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' HideFirstRunExperience 1 -Type DWord
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Google\Chrome' BrowserSignin 0 -Type DWord
# Otherwise they ask now and then whether they should be the default browser, with a window over the page.
foreach ($p in 'Microsoft\Edge', 'Google\Chrome') { Set-ItemProperty "HKLM:\SOFTWARE\Policies\$p" DefaultBrowserSettingEnabled 0 -Type DWord }
$firefox = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox'
New-Item -Force "$firefox\UserMessaging" | Out-Null
New-Item -Force "$firefox\Certificates" | Out-Null
foreach ($n in 'SkipTermsOfUse', 'DontCheckDefaultBrowser', 'DisableTelemetry', 'DisableProfileImport') { Set-ItemProperty $firefox $n 1 -Type DWord }
foreach ($n in 'OverrideFirstRunPage', 'OverridePostUpdatePage') { Set-ItemProperty $firefox $n '' }
Set-ItemProperty "$firefox\UserMessaging" SkipOnboarding 1 -Type DWord
Set-ItemProperty "$firefox\Certificates" ImportEnterpriseRoots 1 -Type DWord
# Firefox asks whether it may put itself on the taskbar, with a message over whatever is in front.
foreach ($p in 'HKCU:', 'HKLM:') { New-Item -Force "$p\SOFTWARE\Policies\Microsoft\Windows\Explorer" | Out-Null; Set-ItemProperty "$p\SOFTWARE\Policies\Microsoft\Windows\Explorer" NoPinningToTaskbar 1 -Type DWord }
# The question about Linux and the window of OneDrive come to the front in the middle of a test, so what shows them starts something else that ends at once.
Get-CimInstance Win32_Process -Filter "Name = 'wsl.exe'" | ForEach-Object { $by = Get-CimInstance Win32_Process -Filter "ProcessId = $($_.ParentProcessId)"; Write-Host "Here before any test: $($_.CommandLine), started by $($by.Name) $($by.CommandLine)" }
foreach ($n in 'wsl.exe', 'OneDrive.exe', 'OneDriveSetup.exe') {
    $starts = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$n"
    New-Item -Force $starts | Out-Null
    Set-ItemProperty $starts Debugger "$env:SystemRoot\System32\systray.exe"
}
# A machine that has just been set up shows a page about privacy over everything, or the Start menu, and asks whether it should get Linux.
Get-Process WWAHost, CloudExperienceHostBroker, UserOOBEBroker, StartMenuExperienceHost, SearchHost, wsl, OneDrive, OneDriveSetup, SystemPropertiesPerformance -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
