# vphone-installer : logique sans interface (état, vérifications, étapes, lecture du journal).
# Chargé par VPhoneInstaller.ps1, qui définit avant : $Root, $InstallerDir, $BackendDir, $MainScript,
# $Distro, $BuildUser, $UbuntuImage, et la fonction Show-Ask (question oui/non dans l'interface).

$StateDir   = Join-Path $env:LOCALAPPDATA 'vphone-installer'
$StateFile  = Join-Path $StateDir 'state.json'
$RunOnceKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
[void](New-Item -ItemType Directory -Force -Path $StateDir)

# =============================================================================== état ===
function Get-State {
    if (Test-Path -LiteralPath $StateFile) {
        try { return Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json } catch { }
    }
    return [pscustomobject]@{ installDir = ''; firmwareDir = ''; ipsw = ''; cloudos = ''; phase = 'new'; step = '' }
}
function Save-State { $script:State | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8 }
$script:State = Get-State

# ======================================================================== utilitaires ===
function ConvertTo-WslPath([string]$p) {
    $full = [IO.Path]::GetFullPath($p)
    if ($full -notmatch '^([A-Za-z]):\\?(.*)$') { throw "chemin non pris en charge : $full" }
    $rest = $Matches[2] -replace '\\', '/'
    return ('/mnt/{0}/{1}' -f $Matches[1].ToLower(), $rest).TrimEnd('/')
}
function Get-FreeGB([string]$path) {
    try {
        $drive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($path))
        return [int]((New-Object IO.DriveInfo($drive)).AvailableFreeSpace / 1GB)
    } catch { return -1 }
}
function Invoke-Hidden([string]$exe, [string]$arguments, [string]$log) {
    # Lance un processus sans fenêtre ; renvoie l'objet Process (non bloquant).
    $psi = @{ FilePath = $exe; ArgumentList = $arguments; WindowStyle = 'Hidden'; PassThru = $true }
    if ($log) { $psi.RedirectStandardOutput = $log; $psi.RedirectStandardError = "$log.err" }
    $p = Start-Process @psi
    # PowerShell 5.1 : sans un accès à Handle tout de suite, ExitCode reste vide une fois le
    # processus terminé (et une étape réussie passait pour un échec « code () »).
    $null = $p.Handle
    return $p
}
# Une ligne dans « Détails » : ce que chaque étape a vérifié, trouvé déjà fait ou lancé.
function Write-Note([string]$text) {
    $script:LogTail.Add(('[{0:HH:mm:ss}] {1}' -f (Get-Date), $text))
    while ($script:LogTail.Count -gt 300) { $script:LogTail.RemoveAt(0) }
}
function Invoke-HiddenWait([string]$exe, [string]$arguments) {
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait
    return $p.ExitCode
}
function Get-WslDistros {
    try {
        $out = & wsl.exe --list --quiet 2>$null
        if ($LASTEXITCODE -ne 0) { return @() }
        # wsl.exe écrit en UTF-16 : PowerShell laisse des NUL dans les lignes.
        return @($out | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ })
    } catch { return @() }
}
function Test-WslReady {
    try {
        $null = & wsl.exe --status 2>$null
        return ($LASTEXITCODE -eq 0)
    } catch { return $false }
}
function Find-VphoneWindows {
    # 1) emplacement par défaut de l'installeur, 2) désinstallation (Programmes et fonctionnalités),
    # 3) raccourci du menu Démarrer. Renvoie le chemin de vphone.cmd ou $null.
    $dirs = New-Object System.Collections.Generic.List[string]
    $dirs.Add((Join-Path $env:LOCALAPPDATA 'Programs\vphone-windows'))
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                   'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                   'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        foreach ($e in @(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
            if (-not ($e.PSObject.Properties['DisplayName'] -and $e.DisplayName -like 'vphone-windows*')) { continue }
            if ($e.PSObject.Properties['InstallLocation'] -and $e.InstallLocation) { $dirs.Add($e.InstallLocation.Trim('"')) }
            if ($e.PSObject.Properties['UninstallString'] -and $e.UninstallString -match '^"?([A-Za-z]:\\[^"]+?)\\[^\\"]+\.exe') { $dirs.Add($Matches[1]) }
        }
    }
    foreach ($d in $dirs) {
        foreach ($c in (Join-Path $d 'vphone.cmd'), (Join-Path $d 'app\vphone.cmd')) {
            if (Test-Path -LiteralPath $c) { return $c }
        }
    }
    $menu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    try {
        $sh = New-Object -ComObject WScript.Shell
        foreach ($l in @(Get-ChildItem -LiteralPath $menu -Recurse -Filter '*vphone*.lnk' -ErrorAction SilentlyContinue)) {
            $lnk = $sh.CreateShortcut($l.FullName)
            foreach ($t in @($lnk.TargetPath, $lnk.Arguments)) {
                if ($t -match '([A-Za-z]:\\[^"]*?)\\(app\\)?vphone\.(cmd|ps1)') {
                    foreach ($c in (Join-Path $Matches[1] 'vphone.cmd'), (Join-Path $Matches[1] 'app\vphone.cmd')) {
                        if (Test-Path -LiteralPath $c) { return $c }
                    }
                }
            }
        }
    } catch { }
    return $null
}

# Dossier téléphone complet (ce que vphone-windows ouvre).
$PhoneFiles = 'Disk.img', 'nvram.bin', 'ecid', 'config.plist', 'SEPStorage'
function Test-PhoneFolder([string]$dir) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return $false }
    foreach ($f in $PhoneFiles) {
        $p = Join-Path $dir $f
        if (-not (Test-Path -LiteralPath $p)) { return $false }
        $it = Get-Item -LiteralPath $p
        if (-not $it.PSIsContainer -and $it.Length -le 0) { return $false }
    }
    return $true
}
function Find-PhoneFolder([string]$installDir) {
    $cands = New-Object System.Collections.Generic.List[string]
    $saved = Join-Path $env:APPDATA 'vphone-windows\vm-folder.txt'
    if (Test-Path -LiteralPath $saved) {
        $t = Get-Content -LiteralPath $saved -Raw -ErrorAction SilentlyContinue
        if ($t) { $cands.Add($t.Trim()) }
    }
    if ($installDir) {
        $vm = Join-Path $installDir 'vm'
        if (Test-Path -LiteralPath $vm) {
            foreach ($d in @(Get-ChildItem -LiteralPath $vm -Directory -ErrorAction SilentlyContinue)) { $cands.Add($d.FullName) }
        }
    }
    foreach ($c in $cands) { if (Test-PhoneFolder $c) { return $c } }
    return $null
}

# Fichiers déjà téléchargés : firmware iOS, cloudOS, image Ubuntu. Parcours en largeur, borné en
# profondeur et en temps, des dossiers où ils sont d'habitude, puis des racines des disques.
$IpswName = 'iPhone17,3_27.0.1_24A446_Restore.ipsw'
function Find-LocalFiles([string[]]$first, [int]$seconds = 12) {
    $r = @{ ipsw = ''; cloudos = ''; ubuntu = '' }
    $skip = '^(Windows|Program Files.*|ProgramData|\$Recycle\.Bin|System Volume Information|AppData|node_modules|\.git|Recovery|PerfLogs|MSOCache)$'
    # Dossiers aux noms parlants (et tout ce qu'ils contiennent) : parcourus avant le reste.
    $hotName = '(?i)vphone|vpphone|ipsw|firmware|download|t[eé]l[eé]charg|iphone|cloudos|ubuntu|wsl|^os$'
    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($d in $first) { if ($d -and (Test-Path -LiteralPath $d)) { $roots.Add($d) } }
    foreach ($n in 'Downloads', 'Desktop', 'Documents') { $roots.Add((Join-Path $env:USERPROFILE $n)) }
    $nRoots = $roots.Count
    foreach ($dr in [IO.DriveInfo]::GetDrives()) { if ($dr.DriveType -eq 'Fixed' -and $dr.IsReady) { $roots.Add($dr.RootDirectory.FullName) } }
    $hot = New-Object 'System.Collections.Generic.Queue[object]'
    $q = New-Object 'System.Collections.Generic.Queue[object]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    for ($k = 0; $k -lt $roots.Count; $k++) {
        if ($seen.Add($roots[$k])) { if ($k -lt $nRoots) { $hot.Enqueue(@($roots[$k], 0, $true)) } else { $q.Enqueue(@($roots[$k], 0, $false)) } }
    }
    $until = (Get-Date).AddSeconds($seconds)
    while (($hot.Count + $q.Count) -gt 0 -and (Get-Date) -lt $until -and -not ($r.ipsw -and $r.cloudos -and $r.ubuntu)) {
        $item = if ($hot.Count) { $hot.Dequeue() } else { $q.Dequeue() }
        $dir = $item[0]; $depth = $item[1]; $isHot = $item[2]
        try { $di = New-Object IO.DirectoryInfo $dir; $files = $di.GetFiles() } catch { continue }
        foreach ($f in $files) {
            $n = $f.Name
            if (-not $r.ipsw -and $n -eq $IpswName -and $f.Length -gt 11GB) { $r.ipsw = $f.FullName }
            elseif (-not $r.cloudos -and $n -like 'cloudOS*.ipsw' -and $f.Length -gt 1GB -and $f.Length -lt 2GB) { $r.cloudos = $f.FullName }
            elseif (-not $r.ubuntu -and ($n -like 'ubuntu*26.04*.tar*' -or $n -like 'ubuntu*26.04*.wsl') -and $f.Length -gt 100MB) { $r.ubuntu = $f.FullName }
        }
        if ($depth -ge 4) { continue }
        try { $subs = $di.GetDirectories() } catch { continue }
        foreach ($s in $subs) {
            if ($s.Name -match $skip -or ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            if (-not $seen.Add($s.FullName)) { continue }
            if ($isHot -or $s.Name -match $hotName) { $hot.Enqueue(@($s.FullName, $depth + 1, $true)) }
            else { $q.Enqueue(@($s.FullName, $depth + 1, $false)) }
        }
    }
    return $r
}
function Find-Firmware([string]$dir) {
    # D'abord le dossier choisi par l'utilisateur, sinon ce qui a été trouvé sur le PC.
    $r = @{ ipsw = ''; cloudos = '' }
    if ($dir -and (Test-Path -LiteralPath $dir)) {
        $files = Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -Filter *.ipsw -File -ErrorAction SilentlyContinue
        $i = $files | Where-Object { $_.Name -eq $IpswName } | Select-Object -First 1
        $c = $files | Where-Object { $_.Name -like 'cloudOS*.ipsw' -and $_.Length -gt 1GB -and $_.Length -lt 2GB } | Select-Object -First 1
        if ($i) { $r.ipsw = $i.FullName }
        if ($c) { $r.cloudos = $c.FullName }
    }
    if ($script:Plan) {
        if (-not $r.ipsw -and $script:Plan.ipsw) { $r.ipsw = $script:Plan.ipsw }
        if (-not $r.cloudos -and $script:Plan.cloudos) { $r.cloudos = $script:Plan.cloudos }
    }
    return $r
}

# ------------------------------------------------------- travail existant dans WSL ---
# probe.sh (backend) est lu dans chaque distribution : outils déjà compilés, iPhone en cours de
# construction, firmwares en cache, sudo sans mot de passe, construction en cours.
# Démarrer une distribution prend 10 à 15 s : les sondes sont lancées en parallèle, sans attendre.
function Start-Probe([string]$distro, [string]$mode, [string]$user = '') {
    $src = ConvertTo-WslPath (Join-Path $BackendDir 'probe.sh')
    $u = if ($user) { "-u $user " } else { '' }
    $out = Join-Path $env:TEMP ('vphone-probe-{0}.txt' -f [guid]::NewGuid().ToString('N'))
    $p = Start-Process -FilePath 'wsl.exe' -ArgumentList "-d $distro $u--exec bash -c `"tr -d '\r' < '$src' | bash -s $mode`"" `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"
    $null = $p.Handle
    return [pscustomobject]@{ distro = $distro; proc = $p; out = $out; started = Get-Date }
}
function Test-ProbeDone($pr, [int]$timeoutSec = 90) {
    if ($pr.proc.HasExited) { return $true }
    if (((Get-Date) - $pr.started).TotalSeconds -gt $timeoutSec) { try { $pr.proc.Kill() } catch { }; return $true }
    return $false
}
function Read-Probe($pr) {
    $out = $pr.out
    $info = @{ vms = @(); cache = @(); tail = @() }
    if (Test-Path -LiteralPath $out) {
        foreach ($l in [IO.File]::ReadAllLines($out)) {
            if ($l -notmatch '^([a-z]+)=(.*)$') { continue }
            switch ($Matches[1]) {
                'vm'    { $info.vms += $Matches[2] }
                'cache' { $info.cache += $Matches[2] }
                'tail'  { $info.tail += $Matches[2] }
                default { $info[$Matches[1]] = $Matches[2] }
            }
        }
    }
    Remove-Item -LiteralPath $out, "$out.err" -ErrorAction SilentlyContinue
    return $info
}
function Invoke-Probe([string]$distro, [string]$mode, [string]$user = '') {
    $pr = Start-Probe $distro $mode $user
    while (-not (Test-ProbeDone $pr)) { Start-Sleep -Milliseconds 200 }
    return Read-Probe $pr
}
function Select-WslWork($probes) {
    # La meilleure distribution à reprendre, ou $null. iPhone fini > iPhone commencé > outils
    # compilés > sources seules ; à égalité, vphone-builder.
    $best = $null
    foreach ($pr in $probes) {
        $d = $pr.distro
        $i = Read-Probe $pr
        if (-not $i.ContainsKey('user')) { continue }
        $vm = $null; $vmSteps = 0
        foreach ($v in $i.vms) {
            $name, $st = $v.Split(':', 2)
            $n = @($st.Split(',') | Where-Object { $_ }).Count
            if (-not $vm -or $n -gt $vmSteps) { $vm = $name; $vmSteps = $n }
        }
        $tools = $i.ContainsKey('qemu') -and $i.ContainsKey('cli')
        $score = 0
        if ($i.ContainsKey('repo')) { $score = 1 }
        if ($tools) { $score = 2 }
        if ($vm) { $score = 3 + $vmSteps }
        if ($score -eq 0) { continue }
        $w = [pscustomobject]@{
            distro = $d; user = $i.user; score = $score; tools = $tools; vm = $vm; vmSteps = $vmSteps
            vmDone = ($vmSteps -ge 9); sudo = $i.ContainsKey('sudo'); busy = ($i.busy -eq '1'); ours = ($i.ours -eq '1')
        }
        if (-not $best -or $w.score -gt $best.score -or ($w.score -eq $best.score -and $d -eq 'vphone-builder')) { $best = $w }
    }
    return $best
}

# ------------------------------------------------------------ plan : quoi réutiliser ---
# Calculé une fois (la sonde WSL prend quelques secondes par distribution), recalculé par
# « Vérifier à nouveau » et au lancement de l'installation.
$script:Plan = $null
$script:PlanProbes = $null
function Start-Plan {
    # Lance les sondes WSL ; Complete-Plan les lit. Test-PlanReady dit si elles ont fini.
    $script:PlanProbes = @()
    if (Test-WslReady) {
        foreach ($d in Get-WslDistros) { if ($d -notlike 'docker-desktop*') { $script:PlanProbes += Start-Probe $d 'detect' } }
    }
}
function Test-PlanReady {
    foreach ($pr in @($script:PlanProbes)) { if (-not (Test-ProbeDone $pr)) { return $false } }
    return $true
}
function Complete-Plan {
    $dir = $script:State.installDir
    $parent = if ($dir) { Split-Path -Parent $dir } else { '' }
    $files = Find-LocalFiles @($script:State.firmwareDir, $dir, $parent)
    while (-not (Test-PlanReady)) { Start-Sleep -Milliseconds 200 }
    $work = Select-WslWork @($script:PlanProbes)
    $script:PlanProbes = $null
    $script:Plan = [pscustomobject]@{
        vphoneWindows = Find-VphoneWindows
        phoneFolder   = Find-PhoneFolder $dir
        ipsw = $files.ipsw; cloudos = $files.cloudos; ubuntu = $files.ubuntu
        work = $work
    }
    return $script:Plan
}
function Get-Plan([bool]$refresh = $false) {
    if ($script:Plan -and -not $refresh) { return $script:Plan }
    if ($null -eq $script:PlanProbes) { Start-Plan }
    return Complete-Plan
}
function Set-StateValue([string]$k, $v) {
    if ($script:State.PSObject.Properties[$k]) { $script:State.$k = $v }
    else { $script:State | Add-Member -NotePropertyName $k -NotePropertyValue $v }
}
function Get-StateValue([string]$k, $default = '') {
    if ($script:State.PSObject.Properties[$k] -and $script:State.$k) { return $script:State.$k }
    return $default
}
# Distribution, utilisateur et nom d'iPhone retenus ; gardés dans l'état pour une reprise.
function Set-BuildTarget {
    $w = if ($script:Plan) { $script:Plan.work } else { $null }
    if ($w) { $script:Distro = $w.distro; $script:BuildUser = $w.user; $vm = $w.vm }
    elseif (Get-StateValue 'distro') {
        $script:Distro = Get-StateValue 'distro'; $script:BuildUser = Get-StateValue 'buildUser' $BuildUser; $vm = Get-StateValue 'vmName'
    } else { $vm = '' }
    if (-not $vm) { $vm = 'ios27' }
    Set-StateValue 'distro' $script:Distro; Set-StateValue 'buildUser' $script:BuildUser; Set-StateValue 'vmName' $vm
}
function Test-PhoneReady { return [bool]($script:Plan -and $script:Plan.phoneFolder) }   # iPhone déjà prêt sur Windows

# ------------------------------------------------------------------ sonde Vulkan (C#) ---
# vphone-windows affiche l'iPhone via Vulkan et exige VK_EXT_external_memory_host.
$vk = @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class VkProbe {
  [DllImport("vulkan-1.dll")] static extern int vkCreateInstance(IntPtr info, IntPtr alloc, out IntPtr inst);
  [DllImport("vulkan-1.dll")] static extern void vkDestroyInstance(IntPtr inst, IntPtr alloc);
  [DllImport("vulkan-1.dll")] static extern int vkEnumeratePhysicalDevices(IntPtr inst, ref uint n, IntPtr[] devs);
  [DllImport("vulkan-1.dll")] static extern void vkGetPhysicalDeviceProperties(IntPtr dev, IntPtr props);
  [DllImport("vulkan-1.dll")] static extern int vkEnumerateDeviceExtensionProperties(IntPtr dev, IntPtr layer, ref uint n, IntPtr props);
  static IntPtr Zeroed(int size) { IntPtr p = Marshal.AllocHGlobal(size); Marshal.Copy(new byte[size], 0, p, size); return p; }
  // Une ligne par carte : "nom|1" si l'extension est là, "nom|0" sinon.
  public static string[] Probe(string ext) {
    List<string> res = new List<string>();
    IntPtr ci = Zeroed(64);               // VkInstanceCreateInfo (x64 : 64 octets)
    Marshal.WriteInt32(ci, 0, 1);         // VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
    IntPtr inst;
    int r = vkCreateInstance(ci, IntPtr.Zero, out inst);
    Marshal.FreeHGlobal(ci);
    if (r != 0) { res.Add("!vkCreateInstance " + r); return res.ToArray(); }
    try {
      uint n = 0; int re = vkEnumeratePhysicalDevices(inst, ref n, null);
      if (re != 0) { res.Add("!vkEnumeratePhysicalDevices " + re); return res.ToArray(); }
      IntPtr[] devs = new IntPtr[n]; vkEnumeratePhysicalDevices(inst, ref n, devs);
      foreach (IntPtr d in devs) {
        IntPtr props = Zeroed(1024);      // VkPhysicalDeviceProperties (824 octets)
        vkGetPhysicalDeviceProperties(d, props);
        string name = Marshal.PtrToStringAnsi(new IntPtr(props.ToInt64() + 20));
        Marshal.FreeHGlobal(props);
        uint m = 0; vkEnumerateDeviceExtensionProperties(d, IntPtr.Zero, ref m, IntPtr.Zero);
        IntPtr e = Zeroed((int)(260 * Math.Max(m, 1)));   // VkExtensionProperties : 260 octets
        vkEnumerateDeviceExtensionProperties(d, IntPtr.Zero, ref m, e);
        bool has = false;
        for (int i = 0; i < m; i++) {
          if (Marshal.PtrToStringAnsi(new IntPtr(e.ToInt64() + 260L * i)) == ext) { has = true; break; }
        }
        Marshal.FreeHGlobal(e);
        res.Add(name + "|" + (has ? "1" : "0"));
      }
    } finally { vkDestroyInstance(inst, IntPtr.Zero); }
    return res.ToArray();
  }
}
'@
function Get-VulkanCheck {
    try {
        if (-not ('VkProbe' -as [type])) { Add-Type -TypeDefinition $vk -Language CSharp }
        $lines = [VkProbe]::Probe('VK_EXT_external_memory_host')
        if ($lines.Count -eq 0) { return @{ ok = $false; detail = 'aucune carte graphique Vulkan trouvée' } }
        if ($lines[0].StartsWith('!')) { return @{ ok = $false; detail = "le pilote Vulkan n'a pas pu initialiser la carte ($($lines[0].Substring(1))) : mettez à jour le pilote graphique" } }
        $good = @($lines | Where-Object { $_.EndsWith('|1') } | ForEach-Object { $_.Split('|')[0] })
        if ($good.Count -gt 0) { return @{ ok = $true; detail = ($good -join ', ') } }
        $names = ($lines | ForEach-Object { $_.Split('|')[0] }) -join ', '
        return @{ ok = $false; detail = "$names : extension VK_EXT_external_memory_host absente" }
    } catch {
        return @{ ok = $false; detail = 'pilote Vulkan introuvable (vulkan-1.dll)' }
    }
}

# ===================================================================== vérifications ===
# Chaque vérification : Name, Level (ok | warn | fail), Detail. Un "fail" bloque l'installation.
function Get-Checks([string]$installDir) {
    $checks = New-Object System.Collections.ArrayList
    function Add-Check($n, $l, $d) { [void]$checks.Add([pscustomobject]@{ Name = $n; Level = $l; Detail = $d }) }

    $os = [Environment]::OSVersion.Version
    if (-not [Environment]::Is64BitOperatingSystem) { Add-Check 'Windows' 'fail' 'Windows 64 bits requis' }
    elseif ($os.Build -lt 19041) { Add-Check 'Windows' 'fail' "build $($os.Build) : Windows 10 2004 (19041) ou plus récent requis" }
    else { Add-Check 'Windows' 'ok' "Windows build $($os.Build), 64 bits" }

    $cs = Get-CimInstance Win32_ComputerSystem
    $ram = [math]::Round($cs.TotalPhysicalMemory / 1GB)
    if ($ram -lt 12) { Add-Check 'Mémoire' 'fail' "$ram Go : 16 Go minimum" }
    elseif ($ram -lt 16) { Add-Check 'Mémoire' 'warn' "$ram Go : 16 Go recommandés, la construction peut échouer" }
    else { Add-Check 'Mémoire' 'ok' "$ram Go" }

    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $threads = [int]$cpu.NumberOfLogicalProcessors
    if ($threads -lt 8) { Add-Check 'Processeur' 'warn' "$($cpu.Name.Trim()) ($threads threads) : ça marchera, mais lentement" }
    else { Add-Check 'Processeur' 'ok' "$($cpu.Name.Trim()) ($threads threads)" }

    $virt = $cs.HypervisorPresent -or $cpu.VirtualizationFirmwareEnabled
    if ($virt) { Add-Check 'Virtualisation' 'ok' 'activée (nécessaire pour WSL2)' }
    else { Add-Check 'Virtualisation' 'fail' 'désactivée : activez Intel VT-x / AMD-V (SVM) dans le BIOS, puis relancez' }

    $g = Get-VulkanCheck
    if ($g.ok) { Add-Check 'Carte graphique' 'ok' $g.detail }
    else { Add-Check 'Carte graphique' 'warn' "$($g.detail). La construction marchera, mais l'écran de l'iPhone risque de rester noir." }

    $plan = Get-Plan
    $w = $plan.work
    $need = if ($plan.phoneFolder) { 5 } elseif ($w -and $w.vm) { 30 } elseif ($w -and $w.tools) { 60 }
            elseif ((Get-WslDistros) -contains $Distro) { 80 } else { 100 }
    if (-not $installDir) { Add-Check 'Espace disque' 'fail' "choisissez un dossier d'installation" }
    else {
        $free = Get-FreeGB $installDir
        if ($free -lt 0) { Add-Check 'Espace disque' 'fail' 'lecteur introuvable' }
        elseif ($free -lt $need) { Add-Check 'Espace disque' 'fail' "$free Go libres : $need Go nécessaires sur ce lecteur" }
        else { Add-Check 'Espace disque' 'ok' "$free Go libres (environ $need Go utilisés)" }
    }

    if (Test-WslReady) { Add-Check 'WSL2' 'ok' 'installé' }
    else { Add-Check 'WSL2' 'warn' "sera installé (droits administrateur demandés une fois, puis redémarrage)" }

    return $checks
}
# Ce qui est déjà sur le PC. Level : reuse (sera réutilisé) ou todo (sera fait depuis zéro).
function Get-Reuse {
    $plan = Get-Plan
    $w = $plan.work
    $list = New-Object System.Collections.ArrayList
    function Add-R($n, $l, $d) { [void]$list.Add([pscustomobject]@{ Name = $n; Level = $l; Detail = $d }) }

    if ($plan.phoneFolder) { Add-R 'iPhone virtuel' 'reuse' "déjà construit : $($plan.phoneFolder)" }
    elseif ($w -and $w.vm) {
        $t = if ($w.vmDone) { 'terminé, il ne reste qu''à le copier' } else { "commencé ($($w.vmSteps) étapes sur 9), la construction reprendra là" }
        Add-R 'iPhone virtuel' 'reuse' "« $($w.vm) » dans $($w.distro) : $t"
    } else { Add-R 'iPhone virtuel' 'todo' 'sera construit (plusieurs heures)' }

    if (-not $plan.phoneFolder) {
        if ($w -and $w.tools) { Add-R 'Outils de build' 'reuse' "déjà compilés dans $($w.distro) (utilisateur $($w.user)) : 1 à 2 h gagnées" }
        elseif ($w) { Add-R 'Outils de build' 'todo' "sources présentes dans $($w.distro), compilation à terminer" }
        else { Add-R 'Outils de build' 'todo' 'seront compilés (1 à 2 h, une seule fois)' }

        if ($w) { Add-R 'Ubuntu (WSL)' 'reuse' "distribution existante : $($w.distro)" }
        elseif ((Get-WslDistros) -contains $Distro) { Add-R 'Ubuntu (WSL)' 'reuse' "distribution existante : $Distro" }
        elseif ($plan.ubuntu) { Add-R 'Ubuntu (WSL)' 'reuse' "image déjà téléchargée : $($plan.ubuntu)" }
        else { Add-R 'Ubuntu (WSL)' 'todo' 'sera téléchargé (environ 1 Go)' }

        if ($w -and $w.vmSteps -ge 3) { Add-R 'Firmware iOS' 'reuse' 'déjà préparé dans WSL' }
        else {
            $fw = Find-Firmware $script:State.firmwareDir
            if ($fw.ipsw) { Add-R 'Firmware iOS' 'reuse' $fw.ipsw } else { Add-R 'Firmware iOS' 'todo' 'sera téléchargé chez Apple (13,5 Go)' }
            if ($fw.cloudos) { Add-R 'Firmware cloudOS' 'reuse' $fw.cloudos } else { Add-R 'Firmware cloudOS' 'todo' 'sera téléchargé chez Apple (1,5 Go)' }
        }
    }
    if ($plan.vphoneWindows) { Add-R 'vphone-windows' 'reuse' "déjà installé : $(Split-Path -Parent $plan.vphoneWindows)" }
    else { Add-R 'vphone-windows' 'todo' 'sera installé (dernière version sur GitHub)' }
    return $list
}
function Get-BestInstallDir {
    # Le lecteur fixe avec le plus d'espace libre.
    $d = [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } |
         Sort-Object AvailableFreeSpace -Descending | Select-Object -First 1
    if ($d) { return (Join-Path $d.RootDirectory.FullName 'vphone') }
    return 'C:\vphone'
}

# ============================================================== progression du build ===
# Repères lus dans build.log -> pourcentage global et texte affiché.
$Milestones = @(
    @{ re = '^@@STAGE sources';                    pct = 1;  text = 'Téléchargement de vphone-linux' },
    @{ re = '^@@STAGE fixes';                      pct = 2;  text = 'Application des correctifs WSL' },
    @{ re = '^@@STAGE setup';                      pct = 3;  text = 'Construction des outils (1 à 2 h, une seule fois)' },
    @{ re = 'waiting for the setup.sh';            pct = 3;  text = 'Une construction des outils tourne déjà : attente de sa fin' },
    @{ re = 'Installing system packages';          pct = 4;  text = 'Installation des paquets Ubuntu' },
    @{ re = 'Installing rustup';                   pct = 7;  text = 'Installation de Rust' },
    @{ re = 'Installing rcodesign';                pct = 8;  text = 'Installation de rcodesign' },
    @{ re = 'Building reims-vgpu';                 pct = 10; text = 'Compilation du GPU virtuel (reims-vgpu)' },
    @{ re = 'Building QEMU';                       pct = 14; text = 'Compilation de QEMU' },
    @{ re = "firmware tooling for Linux";          pct = 18; text = 'Compilation des outils firmware (vphone-cli)' },
    @{ re = 'Building linux-apfs-rw';              pct = 20; text = 'Compilation du module APFS' },
    @{ re = 'building the WSL kernel once';        pct = 21; text = 'Compilation du noyau WSL (10 à 40 min)' },
    @{ re = 'release bundle';                      pct = 27; text = 'Récupération des ROMs de démarrage' },
    @{ re = 'tools already built: setup.sh skipped'; pct = 27; text = 'Outils déjà compilés : réutilisés' },
    @{ re = '^@@STAGE firmware';                   pct = 28; text = 'Préparation du firmware Apple' },
    @{ re = '^@@STAGE create';                     pct = 30; text = "Construction de l'iPhone" },
    @{ re = 'waiting for the create-vm.sh';        pct = 30; text = "Une construction de l'iPhone tourne déjà : attente de sa fin" },
    @{ re = '(▶|•) firmware';                      pct = 31; text = "Téléchargement d'iOS chez Apple (13,5 Go)" },
    @{ re = '(▶|•) gpu-driver';                    pct = 40; text = 'Extraction du pilote graphique (20 à 40 min)' },
    @{ re = '(▶|•) prepare';                       pct = 47; text = 'Préparation du firmware' },
    @{ re = '(▶|•) patch';                         pct = 52; text = 'Modification du firmware' },
    @{ re = '(▶|•) restore';                       pct = 57; text = "Restauration d'iOS dans le disque virtuel (30 à 60 min)" },
    @{ re = '(▶|•) cfw';                           pct = 68; text = 'Installation du firmware modifié (30 à 60 min)' },
    @{ re = '(▶|•) booted';                        pct = 76; text = 'Premier démarrage : migration des données iOS (30 min à 2 h)' },
    @{ re = 'restarting the guest';                pct = 93; text = "Redémarrage de l'iPhone" },
    @{ re = 'is up and unlocked';                  pct = 95; text = "L'iPhone a démarré" },
    @{ re = '^@@STAGE stop';                       pct = 96; text = "Arrêt de l'iPhone dans WSL" },
    @{ re = '^@@STAGE copy';                       pct = 97; text = 'Copie du dossier téléphone vers Windows' }
)

$script:LogPos = 0L
$script:LogTail = New-Object System.Collections.Generic.List[string]
$script:BuildPct = 0
$script:BuildText = ''
$script:BuildResult = $null   # $null | 'done' | 'failed'
$script:BuildMessage = ''

function Read-BuildLog([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -lt $script:LogPos) { $script:LogPos = 0 }
        $fs.Seek($script:LogPos, 'Begin') | Out-Null
        $buf = New-Object byte[] ($fs.Length - $script:LogPos)
        $n = $fs.Read($buf, 0, $buf.Length)
        $script:LogPos += $n
    } finally { $fs.Close() }
    if ($n -le 0) { return }
    $text = [Text.Encoding]::UTF8.GetString($buf, 0, $n) -replace "$([char]27)\[[0-9;]*m", ''
    foreach ($raw in ($text -split "`r?`n|`r")) {
        $line = $raw.TrimEnd()
        if (-not $line) { continue }
        foreach ($m in $Milestones) {
            if ($line -match $m.re -and $m.pct -ge $script:BuildPct) { $script:BuildPct = $m.pct; $script:BuildText = $m.text }
        }
        if ($line -match '^@@DONE (.*)$')   { $script:BuildResult = 'done';   $script:BuildMessage = $Matches[1] }
        if ($line -match '^@@FAILED (.*)$') { $script:BuildResult = 'failed'; $script:BuildMessage = $Matches[1] }
        if ($line -match '^@@STAGE')        { $script:BuildResult = $null }
        $script:LogTail.Add($line)
    }
    while ($script:LogTail.Count -gt 300) { $script:LogTail.RemoveAt(0) }
}

# ===================================================================== les étapes ===
# Chaque étape : Key, Text, Pct, Run. Run renvoie un Process (étape longue, suivie par le
# minuteur) ou $null (déjà faite / terminée tout de suite). Les étapes sont rejouables : une
# reprise (après redémarrage, fermeture...) les reprend depuis la première.
function Get-Paths {
    $dir = $script:State.installDir
    $logs = Join-Path $dir 'logs'
    $vmFolder = if (Test-PhoneReady) { $script:Plan.phoneFolder } else { Join-Path (Join-Path $dir 'vm') (Get-StateValue 'vmName' 'ios27') }
    return @{ dir = $dir; logs = $logs; vm = (Join-Path $dir 'vm'); wsl = (Join-Path $dir 'wsl'); vmFolder = $vmFolder }
}
function Wsl-Args([string]$user, [string]$cmd) { return "-d $Distro -u $user --exec bash -c `"$cmd`"" }
function Test-Reused { return [bool]($script:Plan -and $script:Plan.work -and $script:Plan.work.distro -eq $Distro) }
$script:Prepared = $false

$Steps = @(
    @{ Key = 'wsl'; Text = 'Vérification de WSL2'; Pct = 0; Run = {
        if (Test-PhoneReady) { Write-Note "✓ iPhone déjà construit ($($script:Plan.phoneFolder)) : WSL n'est pas nécessaire"; return $null }
        if (Test-WslReady) { Write-Note '✓ WSL2 déjà installé'; return $null }
        $ok = Show-Ask 'Installer WSL2' ("Windows va demander les droits administrateur, puis il faudra redémarrer le PC. " +
            "L'assistant se rouvrira tout seul après le redémarrage.") 'Installer WSL2' 'Annuler'
        if (-not $ok) { throw 'installation de WSL2 annulée' }
        $p = Start-Process -FilePath 'wsl.exe' -ArgumentList '--install --no-distribution' -Verb RunAs -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "wsl --install a échoué (code $($p.ExitCode))" }
        $cmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{0}" -Resume' -f $MainScript
        New-Item -Path $RunOnceKey -Force | Out-Null
        Set-ItemProperty -Path $RunOnceKey -Name 'vphone-installer' -Value $cmd
        $script:State.step = 'wsl'; Save-State
        if (Show-Ask 'WSL2 est installé' "Redémarrez le PC pour continuer : l'assistant reprendra tout seul." 'Redémarrer' 'Plus tard') { Restart-Computer }
        return 'stop'
    } },
    @{ Key = 'import'; Text = "Import de l'image Ubuntu déjà téléchargée"; Pct = 0; Run = {
        if ((Test-PhoneReady) -or (Test-Reused) -or ((Get-WslDistros) -contains $Distro)) { return $null }
        if (-not ($script:Plan -and $script:Plan.ubuntu)) { return $null }
        $P = Get-Paths
        [void](New-Item -ItemType Directory -Force -Path $P.wsl)
        Write-Note "→ import de l'image Ubuntu déjà téléchargée : $($script:Plan.ubuntu)"
        # Si l'import échoue (format non pris en charge...), l'étape suivante télécharge Ubuntu.
        return Invoke-Hidden 'cmd.exe' ("/c wsl.exe --import $Distro `"$($P.wsl)`" `"$($script:Plan.ubuntu)`" --version 2 & exit 0") `
            (Join-Path $P.logs 'wsl-import.log')
    } },
    @{ Key = 'distro'; Text = "Installation d'Ubuntu (distribution dédiée)"; Pct = 0; Run = {
        if (Test-PhoneReady) { return $null }
        if ((Get-WslDistros) -contains $Distro) {
            $why = if (Test-Reused) { 'réutilisée (travail vphone déjà présent)' } else { 'déjà installée' }
            Write-Note "✓ distribution $Distro $why, utilisateur $BuildUser"; return $null
        }
        $P = Get-Paths
        [void](New-Item -ItemType Directory -Force -Path $P.wsl)
        Write-Note "→ téléchargement et installation d'$UbuntuImage dans $($P.wsl)"
        return Invoke-Hidden 'wsl.exe' ("--install -d $UbuntuImage --name $Distro --location `"$($P.wsl)`" --no-launch --web-download") `
            (Join-Path $P.logs 'wsl-install.log')
    } },
    @{ Key = 'prepare'; Text = 'Configuration de la distribution'; Pct = 1; Run = {
        if (Test-PhoneReady) { return $null }
        if (-not ((Get-WslDistros) -contains $Distro)) { throw "la distribution $Distro n'a pas été créée (voir logs\wsl-install.log)" }
        $P = Get-Paths
        if (Test-Reused) {
            # Distribution existante : on n'y touche que si sudo demande un mot de passe (le build
            # ne peut pas en taper), et seulement avec l'accord de l'utilisateur.
            if ($script:Plan.work.sudo) { Write-Note "✓ sudo sans mot de passe déjà configuré pour $BuildUser : rien à changer"; return $null }
            $ok = Show-Ask 'Autoriser sudo sans mot de passe' ("La construction utilise sudo dans « $Distro ». L'assistant va ajouter la règle " +
                "/etc/sudoers.d/vphone-installer pour l'utilisateur $BuildUser (vous pourrez la supprimer ensuite).") 'Autoriser' 'Annuler'
            if (-not $ok) { throw "sudo sans mot de passe refusé : la construction ne peut pas continuer dans $Distro" }
            $rule = "echo '$BuildUser ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/vphone-installer && chmod 440 /etc/sudoers.d/vphone-installer"
            return Invoke-Hidden 'wsl.exe' (Wsl-Args 'root' $rule) (Join-Path $P.logs 'prepare.log')
        }
        if ($Distro -ne 'vphone-builder') { return $null }   # distribution choisie par -Distro : on n'y touche pas
        # Déjà configurée (utilisateur, sudo, systemd) ? Alors rien à refaire, ni redémarrage.
        $done = Invoke-HiddenWait 'wsl.exe' (Wsl-Args 'root' "id -u $BuildUser >/dev/null 2>&1 && test -f /etc/sudoers.d/$BuildUser && grep -q 'default=$BuildUser' /etc/wsl.conf && command -v git >/dev/null && command -v python3 >/dev/null")
        if ($done -eq 0) { Write-Note "✓ distribution $Distro déjà configurée (utilisateur $BuildUser, sudo, systemd)"; return $null }
        Write-Note "→ configuration de $Distro : utilisateur $BuildUser, sudo sans mot de passe, systemd"
        $script:Prepared = $true
        $src = ConvertTo-WslPath (Join-Path $BackendDir 'prepare-distro.sh')
        return Invoke-Hidden 'wsl.exe' (Wsl-Args 'root' "tr -d '\r' < '$src' | bash -s $BuildUser") (Join-Path $P.logs 'prepare.log')
    } },
    @{ Key = 'restart'; Text = 'Redémarrage de la distribution'; Pct = 1; Run = {
        # Seulement juste après la configuration (systemd, utilisateur par défaut) : jamais quand un
        # build tourne peut-être déjà dans la distribution.
        if ($script:Prepared) { [void](Invoke-HiddenWait 'wsl.exe' "--terminate $Distro"); $script:Prepared = $false }
        return $null
    } },
    @{ Key = 'backend'; Text = 'Copie des scripts de construction'; Pct = 1; Run = {
        if (Test-PhoneReady) { return $null }
        $P = Get-Paths
        $src = ConvertTo-WslPath $BackendDir
        # Écriture dans un fichier temporaire puis mv : un build en cours garde son script intact.
        # Seuls les scripts qui ont changé sont recopiés ; le journal dit lesquels.
        $cmd = "mkdir -p ~/vphone-installer && cd '$src' && for f in *.sh; do d=~/vphone-installer/`$f; tr -d '\r' < `$f > ~/vphone-installer/.`$f.new; if cmp -s ~/vphone-installer/.`$f.new `$d; then rm -f ~/vphone-installer/.`$f.new; echo same `$f; else mv -f ~/vphone-installer/.`$f.new `$d && chmod +x `$d && echo copied `$f; fi; done"
        return Invoke-Hidden 'wsl.exe' (Wsl-Args $BuildUser $cmd) (Join-Path $P.logs 'backend.log')
    }; After = {
        $lines = @(Get-Content -LiteralPath (Join-Path (Get-Paths).logs 'backend.log') -ErrorAction SilentlyContinue)
        $same = @($lines | Where-Object { $_ -like 'same *' }).Count
        $copied = @($lines | Where-Object { $_ -like 'copied *' } | ForEach-Object { $_.Substring(7) })
        if ($copied.Count) { Write-Note "→ scripts de construction mis à jour : $($copied -join ', ')" }
        if ($same) { Write-Note "✓ $same script(s) de construction déjà à jour" }
        if (-not $copied.Count -and -not $same) { throw "les scripts n'ont pas été copiés dans $Distro (voir logs\backend.log.err)" }
    } },
    @{ Key = 'build'; Text = 'Construction'; Pct = 1; Run = {
        if (Test-PhoneReady) { Write-Note "✓ iPhone déjà construit : $($script:Plan.phoneFolder)"; return $null }
        $P = Get-Paths
        [void](New-Item -ItemType Directory -Force -Path $P.vm)
        $fw = Find-Firmware $script:State.firmwareDir
        $home_ = if ($BuildUser -eq 'root') { '/root' } else { "/home/$BuildUser" }
        $a = "-d $Distro -u $BuildUser --exec bash $home_/vphone-installer/vphone-build.sh"
        $a += " --out `"$(ConvertTo-WslPath $P.vm)`" --status-dir `"$(ConvertTo-WslPath $P.logs)`" --name $(Get-StateValue 'vmName' 'ios27')"
        if ($fw.ipsw)    { $a += " --ipsw `"$(ConvertTo-WslPath $fw.ipsw)`"" }
        if ($fw.cloudos) { $a += " --cloudos `"$(ConvertTo-WslPath $fw.cloudos)`"" }
        # Un build déjà en cours (assistant rouvert) : on suit son journal, sans en relancer un.
        $running = Invoke-HiddenWait 'wsl.exe' (Wsl-Args $BuildUser 'pgrep -f [v]phone-build.sh >/dev/null')
        if ($running -eq 0) { Write-Note '✓ une construction tourne déjà : suivi de son journal'; return 'attach' }
        $w = $script:Plan.work
        if ($w -and $w.tools) { Write-Note '✓ outils vphone-linux déjà compilés : setup.sh sera sauté' }
        if ($w -and $w.vm) { Write-Note "✓ iPhone « $($w.vm) » : $($w.vmSteps) étapes sur 9 déjà faites, reprise à la suivante" }
        if ($fw.ipsw) { Write-Note "✓ firmware iOS réutilisé : $($fw.ipsw)" }
        if ($fw.cloudos) { Write-Note "✓ firmware cloudOS réutilisé : $($fw.cloudos)" }
        Write-Note "→ lancement de la construction dans $Distro (journal : logs\build.log)"
        # Nouveau build : on ignore la fin des journaux des essais précédents (anciens @@FAILED).
        $log = Join-Path $P.logs 'build.log'
        $script:LogPos = if (Test-Path -LiteralPath $log) { (Get-Item -LiteralPath $log).Length } else { 0L }
        $script:BuildPct = 0; $script:BuildResult = $null
        return Invoke-Hidden 'wsl.exe' $a $null
    } },
    @{ Key = 'windows'; Text = 'Installation de vphone-windows'; Pct = 98; Run = {
        $vw = Find-VphoneWindows
        if ($vw) { Write-Note "✓ vphone-windows déjà installé : $(Split-Path -Parent $vw)"; return $null }
        Write-Note '→ installation de vphone-windows (dernière version sur GitHub)'
        $P = Get-Paths
        $ps = Join-Path $InstallerDir 'Install-VphoneWindows.ps1'
        return Invoke-Hidden 'powershell.exe' ("-NoProfile -ExecutionPolicy Bypass -File `"$ps`" -Log `"$(Join-Path $P.logs 'vphone-windows.log')`"") $null
    } },
    @{ Key = 'finish'; Text = 'Finalisation'; Pct = 100; Run = {
        $P = Get-Paths
        $saved = Join-Path $env:APPDATA 'vphone-windows\vm-folder.txt'
        [void](New-Item -ItemType Directory -Force -Path (Split-Path $saved -Parent))
        Set-Content -LiteralPath $saved -Value $P.vmFolder -Encoding UTF8
        Remove-ItemProperty -Path $RunOnceKey -Name 'vphone-installer' -ErrorAction SilentlyContinue
        Write-Note "✓ vphone-windows ouvrira directement $($P.vmFolder)"
        return $null
    } }
)

