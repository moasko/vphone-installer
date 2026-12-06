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
    return Start-Process @psi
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
    $cands = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\vphone-windows\vphone.cmd'),
        (Join-Path $env:LOCALAPPDATA 'Programs\vphone-windows\app\vphone.cmd')
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    return $null
}
function Find-Firmware([string]$dir) {
    $r = @{ ipsw = ''; cloudos = '' }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $r }
    $files = Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -Filter *.ipsw -File -ErrorAction SilentlyContinue
    $i = $files | Where-Object { $_.Name -like 'iPhone17,3_27.0.1_24A446_Restore.ipsw' } | Select-Object -First 1
    $c = $files | Where-Object { $_.Name -like 'cloudOS*.ipsw' -and $_.Length -gt 1GB -and $_.Length -lt 2GB } |
         Select-Object -First 1
    if ($i) { $r.ipsw = $i.FullName }
    if ($c) { $r.cloudos = $c.FullName }
    return $r
}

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

    $haveDistro = (Get-WslDistros) -contains $Distro
    $need = if ($haveDistro) { 40 } else { 100 }
    if (-not $installDir) { Add-Check 'Espace disque' 'fail' "choisissez un dossier d'installation" }
    else {
        $free = Get-FreeGB $installDir
        if ($free -lt 0) { Add-Check 'Espace disque' 'fail' 'lecteur introuvable' }
        elseif ($free -lt $need) { Add-Check 'Espace disque' 'fail' "$free Go libres : $need Go nécessaires sur ce lecteur" }
        else { Add-Check 'Espace disque' 'ok' "$free Go libres (environ $need Go utilisés)" }
    }

    if (Test-WslReady) { Add-Check 'WSL2' 'ok' 'installé' }
    else { Add-Check 'WSL2' 'warn' "sera installé (droits administrateur demandés une fois, puis redémarrage)" }

    $fw = Find-Firmware $script:State.firmwareDir
    if ($fw.ipsw) { Add-Check 'Firmware iOS' 'ok' "réutilisé : $(Split-Path -Leaf $fw.ipsw)" }
    else { Add-Check 'Firmware iOS' 'ok' "sera téléchargé chez Apple (environ 13,5 Go)" }
    return $checks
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
    @{ re = 'Installing system packages';          pct = 4;  text = 'Installation des paquets Ubuntu' },
    @{ re = 'Installing rustup';                   pct = 7;  text = 'Installation de Rust' },
    @{ re = 'Installing rcodesign';                pct = 8;  text = 'Installation de rcodesign' },
    @{ re = 'Building reims-vgpu';                 pct = 10; text = 'Compilation du GPU virtuel (reims-vgpu)' },
    @{ re = 'Building QEMU';                       pct = 14; text = 'Compilation de QEMU' },
    @{ re = "firmware tooling for Linux";          pct = 18; text = 'Compilation des outils firmware (vphone-cli)' },
    @{ re = 'Building linux-apfs-rw';              pct = 20; text = 'Compilation du module APFS' },
    @{ re = 'building the WSL kernel once';        pct = 21; text = 'Compilation du noyau WSL (10 à 40 min)' },
    @{ re = 'release bundle';                      pct = 27; text = 'Récupération des ROMs de démarrage' },
    @{ re = '^@@STAGE firmware';                   pct = 28; text = 'Préparation du firmware Apple' },
    @{ re = '^@@STAGE create';                     pct = 30; text = "Construction de l'iPhone" },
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
    return @{
        dir = $dir; logs = (Join-Path $dir 'logs'); vm = (Join-Path $dir 'vm'); wsl = (Join-Path $dir 'wsl')
        vmFolder = (Join-Path (Join-Path $dir 'vm') 'ios27')
    }
}
function Wsl-Args([string]$user, [string]$cmd) { return "-d $Distro -u $user --exec bash -c `"$cmd`"" }

$Steps = @(
    @{ Key = 'wsl'; Text = 'Vérification de WSL2'; Pct = 0; Run = {
        if (Test-WslReady) { return $null }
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
    @{ Key = 'distro'; Text = "Installation d'Ubuntu (distribution dédiée)"; Pct = 0; Run = {
        if ((Get-WslDistros) -contains $Distro) { return $null }
        $P = Get-Paths
        [void](New-Item -ItemType Directory -Force -Path $P.wsl, $P.logs)
        return Invoke-Hidden 'wsl.exe' ("--install -d $UbuntuImage --name $Distro --location `"$($P.wsl)`" --no-launch --web-download") `
            (Join-Path $P.logs 'wsl-install.log')
    } },
    @{ Key = 'prepare'; Text = 'Configuration de la distribution'; Pct = 1; Run = {
        if (-not ((Get-WslDistros) -contains $Distro)) { throw "la distribution $Distro n'a pas été créée (voir logs\wsl-install.log)" }
        if ($Distro -ne 'vphone-builder') { return $null }   # distribution de l'utilisateur : on n'y touche pas
        $P = Get-Paths
        $src = ConvertTo-WslPath (Join-Path $BackendDir 'prepare-distro.sh')
        return Invoke-Hidden 'wsl.exe' (Wsl-Args 'root' "tr -d '\r' < '$src' | bash -s $BuildUser") (Join-Path $P.logs 'prepare.log')
    } },
    @{ Key = 'restart'; Text = 'Redémarrage de la distribution'; Pct = 1; Run = {
        if ($Distro -eq 'vphone-builder') { [void](Invoke-HiddenWait 'wsl.exe' "--terminate $Distro") }
        return $null
    } },
    @{ Key = 'backend'; Text = 'Copie des scripts de construction'; Pct = 1; Run = {
        $P = Get-Paths
        $src = ConvertTo-WslPath $BackendDir
        $cmd = "mkdir -p ~/vphone-installer && cd '$src' && for f in *.sh; do tr -d '\r' < `$f > ~/vphone-installer/`$f; done && chmod +x ~/vphone-installer/*.sh"
        return Invoke-Hidden 'wsl.exe' (Wsl-Args $BuildUser $cmd) (Join-Path $P.logs 'backend.log')
    } },
    @{ Key = 'build'; Text = 'Construction'; Pct = 1; Run = {
        $P = Get-Paths
        [void](New-Item -ItemType Directory -Force -Path $P.vm, $P.logs)
        $fw = Find-Firmware $script:State.firmwareDir
        $a = "-d $Distro -u $BuildUser --exec bash /home/$BuildUser/vphone-installer/vphone-build.sh"
        $a += " --out `"$(ConvertTo-WslPath $P.vm)`" --status-dir `"$(ConvertTo-WslPath $P.logs)`""
        if ($fw.ipsw)    { $a += " --ipsw `"$(ConvertTo-WslPath $fw.ipsw)`"" }
        if ($fw.cloudos) { $a += " --cloudos `"$(ConvertTo-WslPath $fw.cloudos)`"" }
        # Un build déjà en cours (assistant rouvert) : on suit son journal, sans en relancer un.
        $running = Invoke-HiddenWait 'wsl.exe' (Wsl-Args $BuildUser 'pgrep -f [v]phone-build.sh >/dev/null')
        if ($running -eq 0) { return 'attach' }
        # Nouveau build : on ignore la fin des journaux des essais précédents (anciens @@FAILED).
        $log = Join-Path $P.logs 'build.log'
        $script:LogPos = if (Test-Path -LiteralPath $log) { (Get-Item -LiteralPath $log).Length } else { 0L }
        $script:BuildPct = 0; $script:BuildResult = $null
        return Invoke-Hidden 'wsl.exe' $a $null
    } },
    @{ Key = 'windows'; Text = 'Installation de vphone-windows'; Pct = 98; Run = {
        if (Find-VphoneWindows) { return $null }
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
        return $null
    } }
)

