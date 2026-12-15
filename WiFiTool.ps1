# ==========================================================
#  WiFi Tool PRO - przenośne narzędzie do Wi-Fi (Windows 10/11)
#  Autor: New Bot dla Arkadiusza Zimochoda
# ==========================================================
$ErrorActionPreference = 'Continue'
$ScriptPath = $MyInvocation.MyCommand.Path
$AppDir = Split-Path -Parent $ScriptPath

# --- uprawnienia administratora ---
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$ScriptPath`""
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$cs = @"
using System; using System.Runtime.InteropServices;
public static class WlanHelper {
 [DllImport("wlanapi.dll")] static extern uint WlanOpenHandle(uint v, IntPtr r, out uint n, out IntPtr h);
 [DllImport("wlanapi.dll")] static extern uint WlanCloseHandle(IntPtr h, IntPtr r);
 [DllImport("wlanapi.dll")] static extern uint WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr l);
 [DllImport("wlanapi.dll")] static extern uint WlanScan(IntPtr h, ref Guid g, IntPtr s, IntPtr ie, IntPtr r);
 [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);
 public static int Scan(){ IntPtr h; uint n; if(WlanOpenHandle(2,IntPtr.Zero,out n,out h)!=0) return -1; IntPtr l; int c=0;
  if(WlanEnumInterfaces(h,IntPtr.Zero,out l)==0){ int cnt=Marshal.ReadInt32(l);
   for(int i=0;i<cnt;i++){ IntPtr p=new IntPtr(l.ToInt64()+8+i*532); Guid g=(Guid)Marshal.PtrToStructure(p,typeof(Guid));
    if(WlanScan(h,ref g,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero)==0) c++; }
   WlanFreeMemory(l);} WlanCloseHandle(h,IntPtr.Zero); return c; }
}
"@
try { Add-Type -TypeDefinition $cs -ErrorAction Stop } catch {}
try { Add-Type -Name ConWin -Namespace WFT -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);' -ErrorAction Stop; [void][WFT.ConWin]::ShowWindow([WFT.ConWin]::GetConsoleWindow(), 0) } catch {}
# zamknij stare, zawieszone kopie programu
try { Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*WiFiTool.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } } catch {}
$LogFile = Join-Path $AppDir 'blad.log'
function Log-Err($e) { try { Add-Content -Path $LogFile -Value ("[{0}] {1}`r`n{2}" -f (Get-Date), $e.Exception.Message, $e.ScriptStackTrace) -Encoding UTF8 } catch {} }

# ================== FUNKCJE POMOCNICZE ==================
$script:Busy = $false
$script:Wifi = 'WLAN'
$script:ShowPw = $false
$script:Profiles = @()
$OemEnc = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)

function W($tb, $t) {
    if ($null -eq $t) { return }
    $tb.AppendText((($t | Out-String).TrimEnd() -replace "`r?`n", "`r`n") + "`r`n")
    $tb.SelectionStart = $tb.TextLength; $tb.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}
function Hdr($tb, $t) { W $tb ("`r`n===== $t =====  [" + (Get-Date -Format 'HH:mm:ss') + "]") }

function Run-Capture([string]$file, [string]$arguments) {
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo $file, $arguments
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true; $psi.StandardOutputEncoding = $OemEnc; $psi.StandardErrorEncoding = $OemEnc
        $p = [Diagnostics.Process]::Start($psi)
        $o = $p.StandardOutput.ReadToEnd(); $e = $p.StandardError.ReadToEnd(); $p.WaitForExit()
        return ($o + $e)
    } catch { return "BŁĄD: $($_.Exception.Message)" }
}
function Run-Live($tb, [string]$file, [string]$arguments) {
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo $file, $arguments
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true; $psi.StandardOutputEncoding = $OemEnc; $psi.StandardErrorEncoding = $OemEnc
        $p = [Diagnostics.Process]::Start($psi)
        while (-not $p.StandardOutput.EndOfStream) { $l = $p.StandardOutput.ReadLine(); if ($l.Trim()) { W $tb $l } }
        $e = $p.StandardError.ReadToEnd(); if ($e.Trim()) { W $tb $e }
        $p.WaitForExit()
    } catch { W $tb "BŁĄD: $($_.Exception.Message)" }
}
function Ask($msg) { ([Windows.Forms.MessageBox]::Show($msg, 'WiFi Tool PRO', 'YesNo', 'Warning')) -eq 'Yes' }
function Info($msg) { [void][Windows.Forms.MessageBox]::Show($msg, 'WiFi Tool PRO', 'OK', 'Information') }
function Input($prompt, $title = 'WiFi Tool PRO', $def = '') { [Microsoft.VisualBasic.Interaction]::InputBox($prompt, $title, $def) }

function Busy([scriptblock]$sb) {
    if ($script:Busy) { return }
    $script:Busy = $true; $form.Cursor = 'WaitCursor'
    try { & $sb } catch { Log-Err $_; Info ("Błąd: " + $_.Exception.Message) }
    finally { $form.Cursor = 'Default'; $script:Busy = $false }
}

function Get-WifiAdapters { @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.NdisPhysicalMedium -eq 9 -or $_.InterfaceDescription -match 'Wi-?Fi|Wireless|WLAN|802\.11' }) }

function Get-IfInfo {
    $raw = Run-Capture 'netsh.exe' 'wlan show interfaces'
    $i = [ordered]@{ Stan = ''; SSID = ''; BSSID = ''; Sygnal = ''; Kanal = ''; Pasmo = ''; Standard = ''; Rx = ''; Tx = '' }
    foreach ($l in ($raw -split "`r?`n")) {
        if ($l -match '^\s*SSID\s*:\s*(.*)$' -and -not $i.SSID) { $i.SSID = $matches[1].Trim() }
        elseif ($l -match '^\s*(AP\s+)?BSSID\s*:\s*(.*)$' -and -not $i.BSSID) { $i.BSSID = $matches[2].Trim() }
        elseif ($l -match '^\s*(Signal|Sygna\S*)\s*:\s*(\d+)' -and -not $i.Sygnal) { $i.Sygnal = $matches[2] }
        elseif ($l -match '^\s*(Channel|Kanal|Kana\S*)\s*:\s*(\d+)' -and -not $i.Kanal) { $i.Kanal = $matches[2] }
        elseif ($l -match '^\s*(Band|Pasmo)\s*:\s*(.+)$' -and -not $i.Pasmo) { $i.Pasmo = $matches[2].Trim() }
        elseif ($l -match '^\s*(Radio type|Funktyp|Typ radia)\s*:\s*(.+)$' -and -not $i.Standard) { $i.Standard = $matches[2].Trim() }
        elseif ($l -match '^\s*(Receive rate|Empfangsrate|Szybko\S* odbierania)[^:]*:\s*([\d\.,]+)' -and -not $i.Rx) { $i.Rx = $matches[2] }
        elseif ($l -match '^\s*(Transmit rate|\S*bertragungsrate|Szybko\S* wysy\S*|Szybko\S* transm\S*)[^:]*:\s*(?<v>[\d\.,]+)' -and -not $i.Tx) { $i.Tx = $matches['v'] }
        elseif ($l -match '^\s*(State|Status|Stan)\s*:\s*(.+)$' -and -not $i.Stan) { $i.Stan = $matches[2].Trim() }
    }
    if (-not $i.Pasmo -and $i.Kanal) { $i.Pasmo = if ([int]$i.Kanal -gt 14) { '5 GHz' } else { '2.4 GHz' } }
    $i
}
function Get-Gateway { try { (Get-NetIPConfiguration -InterfaceAlias $script:Wifi -ErrorAction Stop).IPv4DefaultGateway.NextHop | Select-Object -First 1 } catch { $null } }
function Get-InternetRoute { try { (Find-NetRoute -RemoteIPAddress 8.8.8.8 -ErrorAction Stop | Where-Object InterfaceAlias | Select-Object -First 1).InterfaceAlias } catch { '?' } }

function Scan-Networks {
    try { [void][WlanHelper]::Scan(); Start-Sleep -Milliseconds 3500 } catch {}
    $raw = Run-Capture 'netsh.exe' "wlan show networks mode=bssid interface=`"$($script:Wifi)`""
    $list = New-Object System.Collections.ArrayList; $ssid = $null; $auth = ''; $cur = $null
    foreach ($l in ($raw -split "`r?`n")) {
        if ($l -match '^SSID\s+\d+\s*:\s*(.*)$') { $ssid = $matches[1].Trim(); if (-not $ssid) { $ssid = '(ukryta sieć)' }; $auth = ''; $cur = $null; continue }
        if ($l -match '^\s*(Authentication|Authentifizierung|Uwierzytelnianie)\s*:\s*(.*)$') { $auth = $matches[2].Trim(); continue }
        if ($l -match '^\s*BSSID\s+\d+\s*:\s*(.*)$') {
            $cur = [pscustomobject]@{ SSID = $ssid; BSSID = $matches[1].Trim(); Sygnal = 0; Kanal = 0; Pasmo = ''; Standard = ''; Zabezpieczenie = $auth }
            [void]$list.Add($cur); continue
        }
        if ($cur) {
            if ($l -match '^\s*(Signal|Sygna\S*)\s*:\s*(\d+)\s*%') { $cur.Sygnal = [int]$matches[2] }
            elseif ($l -match '^\s*(Band|Pasmo)\s*:\s*(.+)$') { $cur.Pasmo = $matches[2].Trim() }
            elseif ($l -match '^\s*(Channel|Kanal|Kana\S*)\s*:\s*(\d+)\s*$') { $cur.Kanal = [int]$matches[2] }
            elseif ($l -match '^\s*(Radio type|Funktyp|Typ radia)\s*:\s*(.+)$') { $cur.Standard = $matches[2].Trim() }
        }
    }
    foreach ($c in $list) { if (-not $c.Pasmo) { $c.Pasmo = if ($c.Kanal -gt 14) { '5 GHz' } else { '2.4 GHz' } } }
    $list
}

function Get-SavedProfiles {
    $tmp = Join-Path $env:TEMP ("wft_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    [void](Run-Capture 'netsh.exe' "wlan export profile key=clear folder=`"$tmp`"")
    $res = @{}
    Get-ChildItem $tmp -Filter *.xml | ForEach-Object {
        try {
            [xml]$x = Get-Content $_.FullName -Raw -Encoding UTF8
            $p = $x.WLANProfile
            $n = [string]$p.name
            if (-not $res.ContainsKey($n)) {
                $res[$n] = [pscustomobject]@{
                    Nazwa = $n; SSID = [string]$p.SSIDConfig.SSID.name
                    Haslo = [string]$p.MSM.security.sharedKey.keyMaterial
                    Zabezpieczenie = [string]$p.MSM.security.authEncryption.authentication
                    Szyfrowanie = [string]$p.MSM.security.authEncryption.encryption
                    Tryb = [string]$p.connectionMode
                }
            }
        } catch {}
    }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    @($res.Values | Sort-Object Nazwa)
}

function New-ProfileXml($ssid, $auth, $pass) {
    $hex = (([Text.Encoding]::UTF8.GetBytes($ssid) | ForEach-Object { $_.ToString('X2') }) -join '')
    $esc = [Security.SecurityElement]::Escape($ssid)
    if ($auth -match 'Open|Offen|Otwarte|open') {
        $sec = '<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>'
    } else {
        $a = if ($auth -match 'WPA3') { 'WPA3SAE' } else { 'WPA2PSK' }
        $pe = [Security.SecurityElement]::Escape($pass)
        $sec = "<authEncryption><authentication>$a</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption><sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>$pe</keyMaterial></sharedKey>"
    }
    @"
<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
<name>$esc</name>
<SSIDConfig><SSID><hex>$hex</hex><name>$esc</name></SSID></SSIDConfig>
<connectionType>ESS</connectionType>
<connectionMode>auto</connectionMode>
<MSM><security>$sec</security></MSM>
</WLANProfile>
"@
}
function Add-ProfileXml($xmlText) {
    $f = Join-Path $env:TEMP ("wft_" + [guid]::NewGuid().ToString('N') + '.xml')
    [IO.File]::WriteAllText($f, $xmlText, (New-Object Text.UTF8Encoding($false)))
    $r = Run-Capture 'netsh.exe' "wlan add profile filename=`"$f`" interface=`"$($script:Wifi)`" user=all"
    Remove-Item $f -Force -ErrorAction SilentlyContinue
    $r
}
function Profile-Exists($name) { (Run-Capture 'netsh.exe' "wlan show profiles") -match [regex]::Escape(": $name") }

function PingStats($tb, $target, $n, $delay = 200) {
    $p = New-Object Net.NetworkInformation.Ping; $times = New-Object System.Collections.ArrayList; $lost = 0
    for ($k = 1; $k -le $n; $k++) {
        try { $r = $p.Send($target, 1500); if ($r.Status -eq 'Success') { [void]$times.Add([int]$r.RoundtripTime) } else { $lost++ } } catch { $lost++ }
        if ($n -ge 20 -and ($k % 10) -eq 0) { W $tb "   ... $k/$n" }
        [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds $delay
    }
    $min = 0; $avg = 0; $max = 0; $jit = 0
    if ($times.Count) {
        $m = $times | Measure-Object -Average -Minimum -Maximum
        $min = $m.Minimum; $max = $m.Maximum; $avg = [math]::Round($m.Average, 1)
        for ($k = 1; $k -lt $times.Count; $k++) { $jit += [math]::Abs($times[$k] - $times[$k - 1]) }
        if ($times.Count -gt 1) { $jit = [math]::Round($jit / ($times.Count - 1), 1) }
    }
    $loss = [math]::Round(100 * $lost / $n, 1)
    $ocena = if ($loss -ge 5 -or $avg -gt 150) { 'ZŁE' } elseif ($loss -gt 0 -or $avg -gt 60 -or $jit -gt 30) { 'ŚREDNIE' } else { 'DOBRE' }
    W $tb ("{0}: wysłane {1}, utracone {2} ({3}%), min {4} ms, śr. {5} ms, max {6} ms, jitter {7} ms  =>  {8}" -f $target, $n, $lost, $loss, $min, $avg, $max, $jit, $ocena)
}

function Test-Dns($tb) {
    $names = 'google.com', 'wp.pl', 'amazon.de', 'microsoft.com'
    foreach ($srv in @($null, '1.1.1.1', '8.8.8.8', '9.9.9.9')) {
        $label = if ($srv) { $srv } else { 'DNS systemowy' }
        $tot = 0; $ok = 0
        foreach ($n in $names) {
            try {
                $sw = [Diagnostics.Stopwatch]::StartNew()
                if ($srv) { [void](Resolve-DnsName $n -Server $srv -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop) }
                else { [void](Resolve-DnsName $n -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop) }
                $sw.Stop(); $tot += $sw.ElapsedMilliseconds; $ok++
            } catch {}
            [Windows.Forms.Application]::DoEvents()
        }
        $sr = if ($ok) { [math]::Round($tot / $ok, 0) } else { '-' }
        W $tb ("{0,-15} odpowiedzi {1}/{2}, średnio {3} ms" -f $label, $ok, $names.Count, $sr)
    }
}

function Speed-Down($tb, $bytes = 50000000) {
    W $tb "Pobieranie (Cloudflare, do 15 s)..."
    $req = [Net.HttpWebRequest]::Create("https://speed.cloudflare.com/__down?bytes=$bytes")
    $req.Timeout = 20000; $req.ReadWriteTimeout = 20000; $req.UserAgent = 'WiFiToolPRO'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $resp = $req.GetResponse(); $s = $resp.GetResponseStream()
    $buf = New-Object byte[] 131072; $tot = 0; $it = 0
    while (($n = $s.Read($buf, 0, $buf.Length)) -gt 0) { $tot += $n; $it++; if ($sw.ElapsedMilliseconds -gt 15000) { break }; if (($it % 40) -eq 0) { [Windows.Forms.Application]::DoEvents() } }
    $sw.Stop(); $s.Close(); $resp.Close()
    $mbps = [math]::Round(($tot * 8 / 1e6) / $sw.Elapsed.TotalSeconds, 1)
    W $tb ("  POBIERANIE: {0} Mb/s  ({1} MB w {2} s)" -f $mbps, [math]::Round($tot / 1MB, 1), [math]::Round($sw.Elapsed.TotalSeconds, 1))
}
function Speed-Up($tb, $bytes = 15000000) {
    W $tb "Wysyłanie (Cloudflare)..."
    $data = New-Object byte[] $bytes; (New-Object Random).NextBytes($data)
    $req = [Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__up')
    $req.Method = 'POST'; $req.Timeout = 30000; $req.ReadWriteTimeout = 30000; $req.ContentType = 'application/octet-stream'
    $req.ContentLength = $bytes; $req.AllowWriteStreamBuffering = $false; $req.UserAgent = 'WiFiToolPRO'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $s = $req.GetRequestStream(); $off = 0
    while ($off -lt $bytes) { $c = [math]::Min(131072, $bytes - $off); $s.Write($data, $off, $c); $off += $c; if (($off / 131072) % 20 -eq 0) { [Windows.Forms.Application]::DoEvents() } }
    $s.Close(); $resp = $req.GetResponse(); $resp.Close(); $sw.Stop()
    $mbps = [math]::Round(($bytes * 8 / 1e6) / $sw.Elapsed.TotalSeconds, 1)
    W $tb ("  WYSYŁANIE: {0} Mb/s" -f $mbps)
}

# ================== GUI ==================
$fontUI = New-Object Drawing.Font('Segoe UI', 9)
$form = New-Object Windows.Forms.Form
$form.Text = 'WiFi Tool PRO  -  wszystko do Wi-Fi'
$form.Size = New-Object Drawing.Size(1200, 800)
$form.MinimumSize = New-Object Drawing.Size(1000, 650)
$form.StartPosition = 'CenterScreen'; $form.Font = $fontUI

$tabs = New-Object Windows.Forms.TabControl; $tabs.Dock = 'Fill'
$form.Controls.Add($tabs)
$top = New-Object Windows.Forms.Panel; $top.Dock = 'Top'; $top.Height = 46; $top.BackColor = [Drawing.Color]::FromArgb(30, 60, 110)
$form.Controls.Add($top)

$lblA = New-Object Windows.Forms.Label; $lblA.Text = 'Karta Wi-Fi:'; $lblA.ForeColor = 'White'; $lblA.Location = '10,15'; $lblA.AutoSize = $true; $top.Controls.Add($lblA)
$cbA = New-Object Windows.Forms.ComboBox; $cbA.DropDownStyle = 'DropDownList'; $cbA.Location = '90,11'; $cbA.Width = 300; $top.Controls.Add($cbA)
$lblLive = New-Object Windows.Forms.Label; $lblLive.ForeColor = [Drawing.Color]::FromArgb(150, 255, 150); $lblLive.Location = '405,14'
$lblLive.Size = New-Object Drawing.Size(770, 22); $lblLive.Anchor = 'Top,Left,Right'; $lblLive.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold); $top.Controls.Add($lblLive)

$pages = @{}
foreach ($t in 'Status', 'Sieci w pobliżu', 'Zapisane sieci i hasła', 'Testy', 'Naprawa / Reset', 'Karta i sterownik', 'Raporty i inne') {
    $pg = New-Object Windows.Forms.TabPage; $pg.Text = $t; $pg.BackColor = [Drawing.Color]::FromArgb(245, 247, 250); $tabs.TabPages.Add($pg); $pages[$t] = $pg
}
$form.PerformLayout()
$PW = $tabs.TabPages[0].ClientSize.Width; $PH = $tabs.TabPages[0].ClientSize.Height
if ($PW -lt 900) { $PW = 1180; $PH = 710 }

function Btn($parent, $text, $x, $y, $w, [scriptblock]$action, $h = 32) {
    $b = New-Object Windows.Forms.Button; $b.Text = $text; $b.Location = New-Object Drawing.Point($x, $y)
    $b.Size = New-Object Drawing.Size($w, $h); $b.Tag = $action; $b.FlatStyle = 'System'
    $b.Add_Click({ Busy $this.Tag }); $parent.Controls.Add($b); $b
}
function OutBox($parent, $x, $y, $w, $h) {
    $t = New-Object Windows.Forms.TextBox; $t.Multiline = $true; $t.ScrollBars = 'Both'; $t.WordWrap = $false; $t.ReadOnly = $true
    $t.Font = New-Object Drawing.Font('Consolas', 9.5); $t.BackColor = [Drawing.Color]::FromArgb(18, 22, 30); $t.ForeColor = [Drawing.Color]::FromArgb(170, 255, 170)
    $t.Location = New-Object Drawing.Point($x, $y); $t.Size = New-Object Drawing.Size($w, $h); $t.Anchor = 'Top,Bottom,Left,Right'
    $t.MaxLength = 0; $parent.Controls.Add($t); $t
}
function Grid($parent, $x, $y, $w, $h, $anchor = 'Top,Left,Right') {
    $g = New-Object Windows.Forms.DataGridView; $g.Location = New-Object Drawing.Point($x, $y); $g.Size = New-Object Drawing.Size($w, $h)
    $g.ReadOnly = $true; $g.AllowUserToAddRows = $false; $g.AllowUserToDeleteRows = $false; $g.SelectionMode = 'FullRowSelect'; $g.MultiSelect = $false
    $g.AutoSizeColumnsMode = 'Fill'; $g.RowHeadersVisible = $false; $g.BackgroundColor = 'White'; $g.Anchor = $anchor
    $parent.Controls.Add($g); $g
}

# ---------------- TAB: STATUS ----------------
$pS = $pages['Status']
$tbS = OutBox $pS 10 52 ($PW - 20) ($PH - 62)
function Do-Status {
    $tbS.Clear()
    Hdr $tbS 'POŁĄCZENIE WI-FI'
    $i = Get-IfInfo
    W $tbS ("Stan:        {0}`r`nSieć (SSID): {1}`r`nPunkt (BSSID): {2}`r`nSygnał:      {3}%`r`nKanał:       {4}  ({5})`r`nStandard:    {6}`r`nPrędkość:    odbiór {7} Mb/s / wysyłanie {8} Mb/s" -f $i.Stan, $i.SSID, $i.BSSID, $i.Sygnal, $i.Kanal, $i.Pasmo, $i.Standard, $i.Rx, $i.Tx)
    if ($i.Sygnal) {
        $s = [int]$i.Sygnal
        $oc = if ($s -ge 80) { 'BARDZO DOBRY' } elseif ($s -ge 60) { 'DOBRY' } elseif ($s -ge 40) { 'SŁABY - możliwe spowolnienia' } else { 'BARDZO SŁABY - podejdź bliżej routera / repeatera' }
        W $tbS "Ocena sygnału: $oc"
    }
    Hdr $tbS 'ADRESY IP'
    try { W $tbS (Get-NetIPConfiguration -InterfaceAlias $script:Wifi -Detailed -ErrorAction Stop | Select-Object InterfaceAlias, IPv4Address, IPv4DefaultGateway, DNSServer, NetProfile | Format-List | Out-String) } catch { W $tbS $_.Exception.Message }
    $r = Get-InternetRoute
    W $tbS "Internet wychodzi przez kartę: $r"
    if ($r -ne $script:Wifi) { W $tbS "UWAGA: ruch internetowy NIE idzie przez Wi-Fi (kabel lub VPN ma pierwszeństwo)." }
    Hdr $tbS 'PEŁNE DANE (netsh)'
    W $tbS (Run-Capture 'netsh.exe' 'wlan show interfaces')
}
Btn $pS 'Odśwież' 10 10 120 { Do-Status } | Out-Null
Btn $pS 'Rozłącz' 140 10 120 { W $tbS (Run-Capture 'netsh.exe' "wlan disconnect interface=`"$($script:Wifi)`"") } | Out-Null
Btn $pS 'Połącz ponownie' 270 10 140 {
    $i = Get-IfInfo; $ssid = $i.SSID
    if (-not $ssid) { $ssid = Input 'Nazwa zapisanej sieci do połączenia:' }
    if ($ssid) { [void](Run-Capture 'netsh.exe' "wlan disconnect interface=`"$($script:Wifi)`""); Start-Sleep 2; W $tbS (Run-Capture 'netsh.exe' "wlan connect name=`"$ssid`" interface=`"$($script:Wifi)`""); Start-Sleep 6; Do-Status }
} | Out-Null
Btn $pS 'Publiczne IP' 420 10 130 { try { $ip = (New-Object Net.WebClient).DownloadString('https://api.ipify.org'); W $tbS "Publiczne IP: $ip" } catch { W $tbS 'Brak internetu / nie udało się pobrać IP.' } } | Out-Null
Btn $pS 'Ustawienia Wi-Fi Windows' 560 10 190 { Start-Process 'ms-settings:network-wifi' } | Out-Null
Btn $pS 'Połączenia sieciowe' 760 10 160 { Start-Process 'ncpa.cpl' } | Out-Null

# ---------------- TAB: SIECI ----------------
$pN = $pages['Sieci w pobliżu']
$gN = Grid $pN 10 52 ($PW - 20) 380
$tbN = OutBox $pN 10 440 ($PW - 20) ($PH - 450)
$script:ScanList = @()
function Do-Scan {
    W $tbN 'Skanowanie...'
    $script:ScanList = Scan-Networks
    $dt = New-Object Data.DataTable
    foreach ($c in 'SSID', 'BSSID') { [void]$dt.Columns.Add($c) }
    [void]$dt.Columns.Add('Sygnał %', [int]); [void]$dt.Columns.Add('Kanał', [int])
    foreach ($c in 'Pasmo', 'Standard', 'Zabezpieczenie') { [void]$dt.Columns.Add($c) }
    foreach ($n in ($script:ScanList | Sort-Object Sygnal -Descending)) { [void]$dt.Rows.Add($n.SSID, $n.BSSID, $n.Sygnal, $n.Kanal, $n.Pasmo, $n.Standard, $n.Zabezpieczenie) }
    $gN.DataSource = $dt
    W $tbN ("Znaleziono {0} punktów dostępowych ({1} sieci)." -f $script:ScanList.Count, (@($script:ScanList | Select-Object -Unique -ExpandProperty SSID)).Count)
}
function Do-ChannelAnalysis {
    if (-not $script:ScanList.Count) { Do-Scan }
    Hdr $tbN 'ANALIZA KANAŁÓW'
    $me = Get-IfInfo
    foreach ($band in '2.4', '5') {
        $set = @($script:ScanList | Where-Object { $_.Pasmo -like "$band*" })
        W $tbN "--- Pasmo $band GHz: $($set.Count) punktów ---"
        $set | Group-Object Kanal | Sort-Object { [int]$_.Name } | ForEach-Object {
            $mx = ($_.Group | Measure-Object Sygnal -Maximum).Maximum
            $mark = if ($me.Kanal -eq $_.Name) { '  <== TWOJE POŁĄCZENIE' } else { '' }
            W $tbN ("  kanał {0,3}: {1} sieci, najsilniejsza {2}%   ({3}){4}" -f $_.Name, $_.Count, $mx, (($_.Group.SSID | Select-Object -Unique) -join ', '), $mark)
        }
    }
    $score = @{}
    foreach ($ch in 1, 6, 11) {
        $sc = 0
        foreach ($n in ($script:ScanList | Where-Object { $_.Pasmo -like '2.4*' })) { $d = [math]::Abs($n.Kanal - $ch); if ($d -lt 5) { $sc += $n.Sygnal * (5 - $d) / 5 } }
        $score[$ch] = [math]::Round($sc)
    }
    $best = ($score.GetEnumerator() | Sort-Object Value | Select-Object -First 1).Name
    W $tbN ("Obciążenie 2.4 GHz: kanał 1 = {0}, kanał 6 = {1}, kanał 11 = {2} (mniej = lepiej)" -f $score[1], $score[6], $score[11])
    W $tbN "ZALECENIE: najlepszy kanał 2.4 GHz w routerze to $best. Na 5 GHz wybierz kanał, którego nie używa nikt w pobliżu (np. 36-48 lub 100+)."
}
Btn $pN 'Skanuj' 10 10 120 { Do-Scan } | Out-Null
Btn $pN 'Połącz z wybraną' 140 10 150 {
    if (-not $gN.CurrentRow) { Info 'Zaznacz sieć na liście.'; return }
    $ssid = [string]$gN.CurrentRow.Cells['SSID'].Value; $auth = [string]$gN.CurrentRow.Cells['Zabezpieczenie'].Value
    if ($ssid -eq '(ukryta sieć)') { $ssid = Input 'Podaj nazwę ukrytej sieci:'; if (-not $ssid) { return } }
    if (-not (Profile-Exists $ssid)) {
        $pw = ''
        if ($auth -notmatch 'Open|Offen|Otwarte') { $pw = Input "Hasło do sieci '$ssid':"; if (-not $pw) { return } }
        W $tbN (Add-ProfileXml (New-ProfileXml $ssid $auth $pw))
    }
    W $tbN (Run-Capture 'netsh.exe' "wlan connect name=`"$ssid`" interface=`"$($script:Wifi)`"")
    Start-Sleep 7; $i = Get-IfInfo; W $tbN "Teraz połączono z: $($i.SSID)  sygnał $($i.Sygnal)%"
} | Out-Null
Btn $pN 'Analiza kanałów + zalecenie' 300 10 210 { Do-ChannelAnalysis } | Out-Null
Btn $pN 'Pokaż surowe dane' 520 10 150 { W $tbN (Run-Capture 'netsh.exe' "wlan show networks mode=bssid interface=`"$($script:Wifi)`"") } | Out-Null

# ---------------- TAB: ZAPISANE ----------------
$pP = $pages['Zapisane sieci i hasła']
$gP = Grid $pP 10 92 ($PW - 20) 380
$tbP = OutBox $pP 10 480 ($PW - 20) ($PH - 490)
function Do-Profiles {
    $script:Profiles = Get-SavedProfiles
    $dt = New-Object Data.DataTable
    foreach ($c in 'Nazwa', 'Hasło', 'Zabezpieczenie', 'Szyfrowanie', 'Tryb łączenia') { [void]$dt.Columns.Add($c) }
    foreach ($p in $script:Profiles) {
        $pw = if (-not $p.Haslo) { '(brak / sieć otwarta)' } elseif ($script:ShowPw) { $p.Haslo } else { '••••••••' }
        $tr = if ($p.Tryb -eq 'auto') { 'automatycznie' } else { 'ręcznie' }
        [void]$dt.Rows.Add($p.Nazwa, $pw, $p.Zabezpieczenie, $p.Szyfrowanie, $tr)
    }
    $gP.DataSource = $dt
    W $tbP "Zapisanych sieci: $($script:Profiles.Count)"
}
function SelP { if (-not $gP.CurrentRow) { Info 'Zaznacz sieć na liście.'; return $null }; $n = [string]$gP.CurrentRow.Cells['Nazwa'].Value; $script:Profiles | Where-Object { $_.Nazwa -eq $n } | Select-Object -First 1 }
$x = 10
Btn $pP 'Odśwież' 10 10 110 { Do-Profiles } | Out-Null
Btn $pP 'Pokaż / ukryj hasła' 130 10 160 { $script:ShowPw = -not $script:ShowPw; Do-Profiles } | Out-Null
Btn $pP 'Kopiuj hasło' 300 10 120 { $p = SelP; if ($p -and $p.Haslo) { [Windows.Forms.Clipboard]::SetText($p.Haslo); W $tbP "Hasło '$($p.Nazwa)' skopiowane do schowka." } } | Out-Null
Btn $pP 'Połącz' 430 10 100 { $p = SelP; if ($p) { W $tbP (Run-Capture 'netsh.exe' "wlan connect name=`"$($p.Nazwa)`" interface=`"$($script:Wifi)`"") } } | Out-Null
Btn $pP 'Zmień hasło' 540 10 120 {
    $p = SelP; if (-not $p) { return }
    if (-not $p.Haslo) { Info 'Ta sieć nie ma hasła (otwarta lub firmowa).'; return }
    $new = Input "Nowe hasło dla '$($p.Nazwa)':" 'Zmień hasło' $p.Haslo
    if (-not $new -or $new -eq $p.Haslo) { return }
    $tmp = Join-Path $env:TEMP ("wft_" + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    [void](Run-Capture 'netsh.exe' "wlan export profile name=`"$($p.Nazwa)`" key=clear folder=`"$tmp`"")
    $f = Get-ChildItem $tmp -Filter *.xml | Select-Object -First 1
    [xml]$x = Get-Content $f.FullName -Raw -Encoding UTF8
    $x.WLANProfile.MSM.security.sharedKey.keyMaterial = $new
    $x.WLANProfile.MSM.security.sharedKey.protected = 'false'
    W $tbP (Add-ProfileXml $x.OuterXml)
    Remove-Item $tmp -Recurse -Force; Do-Profiles
} | Out-Null
Btn $pP 'Auto / ręcznie' 670 10 120 { $p = SelP; if ($p) { $m = if ($p.Tryb -eq 'auto') { 'manual' } else { 'auto' }; W $tbP (Run-Capture 'netsh.exe' "wlan set profileparameter name=`"$($p.Nazwa)`" connectionmode=$m"); Do-Profiles } } | Out-Null
Btn $pP 'Ustaw jako 1. priorytet' 800 10 180 { $p = SelP; if ($p) { W $tbP (Run-Capture 'netsh.exe' "wlan set profileorder name=`"$($p.Nazwa)`" interface=`"$($script:Wifi)`" priority=1") } } | Out-Null
Btn $pP 'Usuń (zapomnij)' 990 10 140 { $p = SelP; if ($p -and (Ask "Usunąć zapisaną sieć '$($p.Nazwa)'?")) { W $tbP (Run-Capture 'netsh.exe' "wlan delete profile name=`"$($p.Nazwa)`""); Do-Profiles } } | Out-Null
Btn $pP 'Kopia zapasowa wszystkich (z hasłami)' 10 50 270 {
    $d = Join-Path $AppDir ("Kopie_WiFi\" + (Get-Date -Format 'yyyy-MM-dd_HH-mm')); New-Item -ItemType Directory -Force $d | Out-Null
    W $tbP (Run-Capture 'netsh.exe' "wlan export profile key=clear folder=`"$d`"")
    $sum = Join-Path $d 'HASLA.txt'
    (Get-SavedProfiles | ForEach-Object { "{0,-35} {1}" -f $_.Nazwa, $_.Haslo }) | Set-Content $sum -Encoding UTF8
    W $tbP "Zapisano w: $d  (UWAGA: hasła zapisane jawnym tekstem)"; Start-Process explorer.exe $d
} | Out-Null
Btn $pP 'Import z kopii (XML)' 290 50 170 {
    $o = New-Object Windows.Forms.OpenFileDialog; $o.Filter = 'Profile Wi-Fi (*.xml)|*.xml'; $o.Multiselect = $true
    $kd = Join-Path $AppDir 'Kopie_WiFi'; if (Test-Path $kd) { $o.InitialDirectory = $kd }
    if ($o.ShowDialog() -eq 'OK') { foreach ($f in $o.FileNames) { W $tbP (Run-Capture 'netsh.exe' "wlan add profile filename=`"$f`" user=all") }; Do-Profiles }
} | Out-Null
Btn $pP 'Dodaj sieć ręcznie' 470 50 160 {
    $ssid = Input 'Nazwa sieci (SSID):'; if (-not $ssid) { return }
    $pw = Input "Hasło (puste = sieć otwarta):"
    $auth = if ($pw) { if (Ask 'Czy sieć używa WPA3? (Nie = WPA2, najczęstsze)') { 'WPA3' } else { 'WPA2' } } else { 'Open' }
    W $tbP (Add-ProfileXml (New-ProfileXml $ssid $auth $pw)); Do-Profiles
} | Out-Null
Btn $pP 'Lista z hasłami do pliku' 640 50 190 {
    $f = Join-Path $AppDir ("Hasla_WiFi_" + (Get-Date -Format 'yyyy-MM-dd') + '.txt')
    (Get-SavedProfiles | ForEach-Object { "Sieć: {0}`r`nHasło: {1}`r`nZabezp.: {2}`r`n" -f $_.Nazwa, $_.Haslo, $_.Zabezpieczenie }) | Set-Content $f -Encoding UTF8
    Start-Process notepad.exe $f
} | Out-Null

# ---------------- TAB: TESTY ----------------
$pT = $pages['Testy']
$tbT = OutBox $pT 10 92 ($PW - 20) ($PH - 102)
function Test-Header {
    $i = Get-IfInfo; $gw = Get-Gateway; $r = Get-InternetRoute
    W $tbT ("Wi-Fi: {0} | sygnał {1}% | kanał {2} ({3}) | {4}/{5} Mb/s | brama {6}" -f $i.SSID, $i.Sygnal, $i.Kanal, $i.Pasmo, $i.Rx, $i.Tx, $gw)
    if ($r -ne $script:Wifi) { W $tbT "UWAGA: internet idzie teraz przez '$r', nie przez Wi-Fi. Testy internetu mierzą tamto połączenie." }
}
function Full-Test {
    Hdr $tbT 'PEŁNY TEST'
    Test-Header
    $gw = Get-Gateway
    if ($gw) { PingStats $tbT $gw 20 100 } else { W $tbT 'Brak bramy na Wi-Fi.' }
    PingStats $tbT '8.8.8.8' 20 150
    PingStats $tbT '1.1.1.1' 10 150
    Test-Dns $tbT
    try { Speed-Down $tbT } catch { W $tbT "Test pobierania nieudany: $($_.Exception.Message)" }
    try { Speed-Up $tbT } catch { W $tbT "Test wysyłania nieudany: $($_.Exception.Message)" }
    W $tbT 'KONIEC PEŁNEGO TESTU.'
}
Btn $pT 'PEŁNY TEST' 10 10 130 { Full-Test } | Out-Null
Btn $pT 'Ping routera' 150 10 120 { Hdr $tbT 'PING ROUTERA'; $gw = Get-Gateway; if ($gw) { PingStats $tbT $gw 30 100 } else { W $tbT 'Brak bramy.' } } | Out-Null
Btn $pT 'Ping internetu' 280 10 120 { Hdr $tbT 'PING INTERNETU'; Test-Header; PingStats $tbT '8.8.8.8' 30 150; PingStats $tbT '1.1.1.1' 30 150 } | Out-Null
Btn $pT 'Test DNS' 410 10 100 { Hdr $tbT 'TEST DNS'; Test-Dns $tbT } | Out-Null
Btn $pT 'Test prędkości' 520 10 130 { Hdr $tbT 'TEST PRĘDKOŚCI'; Test-Header; try { Speed-Down $tbT; Speed-Up $tbT } catch { W $tbT "Błąd: $($_.Exception.Message)" } } | Out-Null
Btn $pT 'Stabilność (60 s)' 660 10 140 {
    Hdr $tbT 'TEST STABILNOŚCI 60 s (router + internet)'; Test-Header
    $gw = Get-Gateway; if ($gw) { PingStats $tbT $gw 60 900 }; PingStats $tbT '8.8.8.8' 30 300
} | Out-Null
Btn $pT 'Traceroute' 810 10 110 { Hdr $tbT 'TRASA DO INTERNETU'; Run-Live $tbT 'tracert.exe' '-d -h 15 -w 800 8.8.8.8' } | Out-Null
Btn $pT 'Wyczyść' 930 10 90 { $tbT.Clear() } | Out-Null
$tmrMon = New-Object Windows.Forms.Timer; $tmrMon.Interval = 2000
$tmrMon.Add_Tick({ $i = Get-IfInfo; W $tbT ("{0}  {1,-22} sygnał {2,3}%  kanał {3,3}  odb. {4,6}  wys. {5,6} Mb/s  {6}" -f (Get-Date -Format 'HH:mm:ss'), $i.SSID, $i.Sygnal, $i.Kanal, $i.Rx, $i.Tx, $i.BSSID) })
$btnMon = New-Object Windows.Forms.Button; $btnMon.Text = 'Monitor sygnału START'; $btnMon.Location = '10,50'; $btnMon.Size = '200,32'; $pT.Controls.Add($btnMon)
$btnMon.Add_Click({ if ($tmrMon.Enabled) { $tmrMon.Stop(); $btnMon.Text = 'Monitor sygnału START' } else { Hdr $tbT 'MONITOR SYGNAŁU (co 2 s) - chodź z laptopem i patrz'; $tmrMon.Start(); $btnMon.Text = 'Monitor sygnału STOP' } })
Btn $pT 'Zapisz wyniki do pliku' 220 50 180 {
    $d = Join-Path $AppDir 'Raporty'; New-Item -ItemType Directory -Force $d | Out-Null
    $f = Join-Path $d ("testy_" + (Get-Date -Format 'yyyy-MM-dd_HH-mm') + '.txt'); $tbT.Text | Set-Content $f -Encoding UTF8; W $tbT "Zapisano: $f"
} | Out-Null

# ---------------- TAB: NAPRAWA ----------------
$pR = $pages['Naprawa / Reset']
$tbR = OutBox $pR 470 10 ($PW - 480) ($PH - 20)
function Restart-Adapter { W $tbR "Wyłączam kartę $($script:Wifi)..."; Disable-NetAdapter -Name $script:Wifi -Confirm:$false; Start-Sleep 4; W $tbR 'Włączam...'; Enable-NetAdapter -Name $script:Wifi -Confirm:$false; Start-Sleep 8; W $tbR 'Karta uruchomiona ponownie.' }
$repairs = @(
    @('SZYBKA NAPRAWA (automatyczna)', {
        Hdr $tbR 'SZYBKA NAPRAWA'; $ssid = (Get-IfInfo).SSID
        W $tbR (Run-Capture 'ipconfig.exe' '/flushdns'); Restart-Adapter
        if ($ssid) { W $tbR (Run-Capture 'netsh.exe' "wlan connect name=`"$ssid`" interface=`"$($script:Wifi)`""); Start-Sleep 6 }
        W $tbR (Run-Capture 'ipconfig.exe' "/renew `"$($script:Wifi)`"")
        $gw = Get-Gateway; if ($gw) { PingStats $tbR $gw 10 100 }; PingStats $tbR '8.8.8.8' 10 150; W $tbR 'GOTOWE.' }),
    @('Rozłącz i połącz ponownie', { Hdr $tbR 'PONOWNE POŁĄCZENIE'; $ssid = (Get-IfInfo).SSID; [void](Run-Capture 'netsh.exe' "wlan disconnect interface=`"$($script:Wifi)`""); Start-Sleep 3; if ($ssid) { W $tbR (Run-Capture 'netsh.exe' "wlan connect name=`"$ssid`" interface=`"$($script:Wifi)`"") } }),
    @('Restart karty Wi-Fi', { Hdr $tbR 'RESTART KARTY'; Restart-Adapter }),
    @('Restart usługi WLAN (WlanSvc)', { Hdr $tbR 'RESTART USŁUGI WLAN'; Restart-Service WlanSvc -Force; Start-Sleep 5; W $tbR (Get-Service WlanSvc | Format-List Name, Status | Out-String) }),
    @('Wyczyść pamięć DNS', { Hdr $tbR 'FLUSH DNS'; W $tbR (Run-Capture 'ipconfig.exe' '/flushdns') }),
    @('Odnów adres IP (DHCP)', { Hdr $tbR 'ODNOWIENIE IP'; W $tbR (Run-Capture 'ipconfig.exe' "/release `"$($script:Wifi)`""); W $tbR (Run-Capture 'ipconfig.exe' "/renew `"$($script:Wifi)`"") }),
    @('Max wydajność karty (bez oszczędzania)', {
        Hdr $tbR 'WYŁĄCZENIE OSZCZĘDZANIA ENERGII'
        try { Disable-NetAdapterPowerManagement -Name $script:Wifi -ErrorAction Stop; W $tbR 'Oszczędzanie energii karty: wyłączone.' } catch { W $tbR $_.Exception.Message }
        foreach ($m in '/setacvalueindex', '/setdcvalueindex') { [void](Run-Capture 'powercfg.exe' "$m SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0") }
        [void](Run-Capture 'powercfg.exe' '/setactive SCHEME_CURRENT'); W $tbR 'Plan zasilania: karta bezprzewodowa = maksymalna wydajność.' }),
    @('DNS: Cloudflare 1.1.1.1', { Set-DnsClientServerAddress -InterfaceAlias $script:Wifi -ServerAddresses '1.1.1.1', '1.0.0.1'; [void](Run-Capture 'ipconfig.exe' '/flushdns'); W $tbR 'DNS ustawiony na Cloudflare.' }),
    @('DNS: Google 8.8.8.8', { Set-DnsClientServerAddress -InterfaceAlias $script:Wifi -ServerAddresses '8.8.8.8', '8.8.4.4'; [void](Run-Capture 'ipconfig.exe' '/flushdns'); W $tbR 'DNS ustawiony na Google.' }),
    @('DNS: automatyczny (z routera)', { Set-DnsClientServerAddress -InterfaceAlias $script:Wifi -ResetServerAddresses; [void](Run-Capture 'ipconfig.exe' '/flushdns'); W $tbR 'DNS automatyczny.' }),
    @('Reset Winsock (restart PC)', { if (Ask 'Zresetować Winsock? Potem trzeba zrestartować komputer.') { Hdr $tbR 'RESET WINSOCK'; W $tbR (Run-Capture 'netsh.exe' 'winsock reset') } }),
    @('Reset TCP/IP (restart PC)', { if (Ask 'Zresetować stos TCP/IP? Ręczne ustawienia IP zostaną skasowane. Potem restart komputera.') { Hdr $tbR 'RESET TCP/IP'; W $tbR (Run-Capture 'netsh.exe' 'int ip reset'); W $tbR (Run-Capture 'netsh.exe' 'int ipv6 reset') } }),
    @('Przeinstaluj sterownik karty', {
        if (-not (Ask 'Odinstalować kartę Wi-Fi i od razu wykryć ją ponownie? Wi-Fi zniknie na ok. 30 s.')) { return }
        Hdr $tbR 'PONOWNA INSTALACJA KARTY'; $id = (Get-NetAdapter -Name $script:Wifi).PnPDeviceID; W $tbR "Urządzenie: $id"
        W $tbR (Run-Capture 'pnputil.exe' "/remove-device `"$id`""); Start-Sleep 3; W $tbR (Run-Capture 'pnputil.exe' '/scan-devices'); Start-Sleep 10
        Refresh-Adapters; W $tbR 'Gotowe. Sprawdź zakładkę Status.' }),
    @('PEŁNY RESET SIECI (restart PC)', {
        if (-not (Ask "Pełny reset sieci: Winsock + TCP/IP + DNS + IP + usunięcie i ponowna instalacja kart sieciowych (jak 'Reset sieci' w Windows). VPN-y i wirtualne karty mogą wymagać ponownej konfiguracji. Kontynuować?")) { return }
        Hdr $tbR 'PEŁNY RESET SIECI'
        foreach ($c in @(@('ipconfig.exe', '/flushdns'), @('netsh.exe', 'winsock reset'), @('netsh.exe', 'int ip reset'), @('netsh.exe', 'int ipv6 reset'), @('netcfg.exe', '-d'))) { W $tbR ("> " + $c[0] + ' ' + $c[1]); W $tbR (Run-Capture $c[0] $c[1]) }
        if (Ask 'Gotowe. Uruchomić teraz ponownie komputer?') { Restart-Computer -Force } }),
    @('Menedżer urządzeń', { Start-Process devmgmt.msc }),
    @('Uruchom ponownie komputer', { if (Ask 'Uruchomić ponownie komputer teraz?') { Restart-Computer -Force } })
)
$ry = 10; $col = 0
foreach ($r in $repairs) { Btn $pR $r[0] (10 + $col * 225) $ry 215 $r[1] 40 | Out-Null; $col++; if ($col -gt 1) { $col = 0; $ry += 48 } }

# ---------------- TAB: KARTA ----------------
$pK = $pages['Karta i sterownik']
$gK = Grid $pK 10 52 ($PW - 20) 300
$lblK = New-Object Windows.Forms.Label; $lblK.Text = 'Nowa wartość:'; $lblK.Location = '10,368'; $lblK.AutoSize = $true; $pK.Controls.Add($lblK)
$cbK = New-Object Windows.Forms.ComboBox; $cbK.Location = '110,364'; $cbK.Width = 300; $pK.Controls.Add($cbK)
$tbK = OutBox $pK 10 405 ($PW - 20) ($PH - 415)
$script:AdvProps = @()
function Do-Adapter {
    $tbK.Clear(); Hdr $tbK 'KARTA'
    W $tbK (Get-NetAdapter -Name $script:Wifi | Format-List Name, InterfaceDescription, Status, LinkSpeed, MacAddress, DriverVersion, DriverDate, DriverProvider, DriverInformation, PnPDeviceID | Out-String)
    try { W $tbK (Get-NetAdapterPowerManagement -Name $script:Wifi -ErrorAction Stop | Format-List AllowComputerToTurnOffDevice, WakeOnMagicPacket | Out-String) } catch {}
    $script:AdvProps = @(Get-NetAdapterAdvancedProperty -Name $script:Wifi -ErrorAction SilentlyContinue)
    $dt = New-Object Data.DataTable
    foreach ($c in 'Ustawienie', 'Wartość', 'Słowo kluczowe', 'Możliwe wartości') { [void]$dt.Columns.Add($c) }
    foreach ($p in $script:AdvProps) { [void]$dt.Rows.Add($p.DisplayName, $p.DisplayValue, $p.RegistryKeyword, (($p.ValidDisplayValues) -join ' | ')) }
    $gK.DataSource = $dt
}
$gK.Add_SelectionChanged({
    if (-not $gK.CurrentRow) { return }
    $kw = [string]$gK.CurrentRow.Cells['Słowo kluczowe'].Value
    $p = $script:AdvProps | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
    $cbK.Items.Clear(); if ($p -and $p.ValidDisplayValues) { $cbK.Items.AddRange([object[]]$p.ValidDisplayValues) }; if ($p) { $cbK.Text = [string]$p.DisplayValue }
})
Btn $pK 'Odśwież' 10 10 110 { Do-Adapter } | Out-Null
Btn $pK 'Szczegóły sterownika (netsh)' 130 10 220 { Hdr $tbK 'STEROWNIK'; W $tbK (Run-Capture 'netsh.exe' 'wlan show drivers') } | Out-Null
Btn $pK 'Możliwości karty' 360 10 150 { Hdr $tbK 'MOŻLIWOŚCI'; W $tbK (Run-Capture 'netsh.exe' 'wlan show wirelesscapabilities') } | Out-Null
Btn $pK 'Przywróć domyślne ustawienia karty' 520 10 260 { if (Ask 'Przywrócić wszystkie zaawansowane ustawienia karty do domyślnych?') { Reset-NetAdapterAdvancedProperty -Name $script:Wifi -DisplayName '*'; Start-Sleep 5; Do-Adapter } } | Out-Null
Btn $pK 'Aktualizacja sterownika Intel' 790 10 210 { Start-Process 'https://www.intel.com/content/www/us/en/support/detect.html' } | Out-Null
Btn $pK 'Zastosuj' 420 360 110 {
    if (-not $gK.CurrentRow) { return }
    $kw = [string]$gK.CurrentRow.Cells['Słowo kluczowe'].Value; $v = $cbK.Text
    if (Ask "Ustawić '$($gK.CurrentRow.Cells['Ustawienie'].Value)' = '$v'? Karta na chwilę się rozłączy.") {
        Set-NetAdapterAdvancedProperty -Name $script:Wifi -RegistryKeyword $kw -DisplayValue $v; Start-Sleep 5; W $tbK "Ustawiono $kw = $v"; Do-Adapter
    }
} | Out-Null

# ---------------- TAB: RAPORTY ----------------
$pO = $pages['Raporty i inne']
$tbO = OutBox $pO 10 92 ($PW - 20) ($PH - 102)
Btn $pO 'Raport WLAN Windows (HTML)' 10 10 210 {
    Hdr $tbO 'RAPORT WLAN'; W $tbO (Run-Capture 'netsh.exe' 'wlan show wlanreport')
    $f = "$env:ProgramData\Microsoft\Windows\WlanReport\wlan-report-latest.html"; if (Test-Path $f) { Start-Process $f }
} | Out-Null
Btn $pO 'Historia rozłączeń (24 h)' 230 10 190 {
    Hdr $tbO 'ZDARZENIA WI-FI'
    try {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; StartTime = (Get-Date).AddDays(-1) } -ErrorAction Stop
        $disc = @($ev | Where-Object { $_.Id -in 8003, 11004, 11005, 8002 })
        W $tbO ("Ostatnie 24 h: {0} zdarzeń, rozłączeń/błędów: {1}" -f $ev.Count, $disc.Count)
        $ev | Select-Object -First 80 | ForEach-Object { W $tbO ("{0}  [{1}]  {2}" -f $_.TimeCreated.ToString('dd.MM HH:mm:ss'), $_.Id, (($_.Message -split "`r?`n")[0])) }
    } catch { W $tbO "Brak zdarzeń: $($_.Exception.Message)" }
} | Out-Null
Btn $pO 'Pełny raport do pliku' 430 10 170 {
    $d = Join-Path $AppDir 'Raporty'; New-Item -ItemType Directory -Force $d | Out-Null
    $f = Join-Path $d ("raport_" + $env:COMPUTERNAME + "_" + (Get-Date -Format 'yyyy-MM-dd_HH-mm') + '.txt')
    $sb = New-Object Text.StringBuilder
    foreach ($c in @(@('netsh.exe', 'wlan show interfaces'), @('netsh.exe', 'wlan show drivers'), @('netsh.exe', 'wlan show profiles'), @('netsh.exe', 'wlan show networks mode=bssid'), @('ipconfig.exe', '/all'), @('route.exe', 'print -4'))) {
        [void]$sb.AppendLine("===== $($c[0]) $($c[1]) ====="); [void]$sb.AppendLine((Run-Capture $c[0] $c[1]))
    }
    [void]$sb.AppendLine('===== Zaawansowane ustawienia karty ====='); [void]$sb.AppendLine((Get-NetAdapterAdvancedProperty -Name $script:Wifi | Format-Table DisplayName, DisplayValue -AutoSize | Out-String))
    [System.IO.File]::WriteAllText($f, $sb.ToString(), [Text.Encoding]::UTF8)
    W $tbO "Zapisano: $f"; Start-Process notepad.exe $f
} | Out-Null
Btn $pO 'Profil sieci: Prywatna' 610 10 170 { Set-NetConnectionProfile -InterfaceAlias $script:Wifi -NetworkCategory Private; W $tbO (Get-NetConnectionProfile -InterfaceAlias $script:Wifi | Format-List Name, NetworkCategory, IPv4Connectivity | Out-String) } | Out-Null
Btn $pO 'Hotspot Windows' 790 10 140 { Start-Process 'ms-settings:network-mobilehotspot' } | Out-Null
Btn $pO 'Router FRITZ!Box' 940 10 150 { Start-Process 'http://192.168.178.1' } | Out-Null
Btn $pO 'Wszystkie karty sieciowe' 10 50 210 { Hdr $tbO 'KARTY SIECIOWE'; W $tbO (Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed -AutoSize | Out-String) } | Out-Null
Btn $pO 'Kolejność tras (co ma pierwszeństwo)' 230 50 260 { Hdr $tbO 'TRASY'; W $tbO (Get-NetIPInterface -AddressFamily IPv4 | Where-Object ConnectionState -eq 'Connected' | Sort-Object InterfaceMetric | Format-Table InterfaceAlias, InterfaceMetric -AutoSize | Out-String); W $tbO "Internet idzie przez: $(Get-InternetRoute)" } | Out-Null
Btn $pO 'Otwórz folder programu' 500 50 190 { Start-Process explorer.exe $AppDir } | Out-Null

# ---------------- KARTA + LIVE ----------------
function Refresh-Adapters {
    $cbA.Items.Clear(); $ads = Get-WifiAdapters
    foreach ($a in $ads) { [void]$cbA.Items.Add($a.Name) }
    if ($cbA.Items.Count) { $idx = [Math]::Max(0, $cbA.Items.IndexOf($script:Wifi)); $cbA.SelectedIndex = $idx } else { $lblLive.Text = 'Nie znaleziono karty Wi-Fi!' }
}
$cbA.Add_SelectedIndexChanged({ if ($cbA.SelectedItem) { $script:Wifi = [string]$cbA.SelectedItem } })
function Update-Live {
    $i = Get-IfInfo
    if ($i.SSID) { $lblLive.Text = ("Połączono: {0}   |   sygnał {1}%   |   kanał {2} ({3})   |   {4} Mb/s" -f $i.SSID, $i.Sygnal, $i.Kanal, $i.Pasmo, $i.Rx) }
    else { $lblLive.Text = "Brak połączenia Wi-Fi ($($i.Stan))" }
}
$tmrLive = New-Object Windows.Forms.Timer; $tmrLive.Interval = 4000
$tmrLive.Add_Tick({ if (-not $script:Busy -and -not $tmrMon.Enabled) { Update-Live } })

$tabs.Add_SelectedIndexChanged({
    $t = $tabs.SelectedTab.Text
    if ($t -eq 'Sieci w pobliżu' -and $gN.Rows.Count -eq 0) { Busy { Do-Scan } }
    elseif ($t -eq 'Zapisane sieci i hasła' -and $gP.Rows.Count -eq 0) { Busy { Do-Profiles } }
    elseif ($t -eq 'Karta i sterownik' -and $gK.Rows.Count -eq 0) { Busy { Do-Adapter } }
})
$form.Add_Shown({ $form.WindowState = 'Normal'; $form.Activate(); $form.TopMost = $true; $form.TopMost = $false; try { Refresh-Adapters; Update-Live } catch { Log-Err $_ }; $tmrLive.Start(); Busy { Do-Status } })
$form.Add_FormClosing({ $tmrLive.Stop(); $tmrMon.Stop() })
try { [void]$form.ShowDialog() } catch { Log-Err $_; Info ("Błąd programu: " + $_.Exception.Message + "`r`nSzczegóły w pliku blad.log") }
