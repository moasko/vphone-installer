# vphone-installer : installe un iPhone virtuel (iOS 27, vphone-windows) depuis une seule fenêtre.
# Aucune commande à taper : vérifications, WSL2, distribution de build dédiée, construction du
# dossier téléphone (vphone-linux), copie vers Windows, installation de vphone-windows, lancement.
# Interface WPF au style macOS (mode sombre) : feux de fenêtre, barre latérale, listes groupées.
#
#   Double-cliquer Install-VPhone.cmd, ou :
#   powershell -ExecutionPolicy Bypass -STA -File VPhoneInstaller.ps1 [-Resume] [-Distro nom]
#   ... -SelfTest              vérifications dans la console, sans fenêtre
#   ... -Screenshot <dossier>  captures des pages (données de démonstration), puis quitte
param(
    [switch]$Resume,
    [string]$Distro = 'vphone-builder',
    [string]$BuildUser = 'vphone',
    [string]$UbuntuImage = 'Ubuntu-26.04',
    [switch]$SelfTest,
    [string]$Screenshot = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$InstallerDir = $PSScriptRoot
$Root         = Split-Path -Parent $InstallerDir
$BackendDir   = Join-Path $Root 'backend'
$MainScript   = $PSCommandPath
$AppTitle     = 'vphone Installer'
$AppVersion   = '0.3.1'

. (Join-Path $InstallerDir 'lib\Core.ps1')

if ($SelfTest) {
    $dir = if ($script:State.installDir) { $script:State.installDir } else { Get-BestInstallDir }
    "Dossier : $dir"
    $script:State.installDir = $dir
    $t = Measure-Command { [void](Get-Plan) }
    "Inventaire ({0:n1} s) :" -f $t.TotalSeconds
    Get-Reuse | Format-Table -AutoSize | Out-String -Width 200
    if ($script:Plan.work) { "Reprise WSL : " + ($script:Plan.work | Out-String).Trim() }
    Get-Checks $dir | Format-Table -AutoSize | Out-String -Width 200
    "WSL : $(ConvertTo-WslPath $dir)"
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# ============================================================================ thème ===
# Couleurs du mode sombre de macOS (systemBlue, systemGreen…), police SF si présente.
$ThemeXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <SolidColorBrush x:Key="Blue" Color="#0A84FF"/>
  <SolidColorBrush x:Key="Label" Color="#F5F5F7"/>
  <SolidColorBrush x:Key="Secondary" Color="#98989D"/>
  <SolidColorBrush x:Key="Tertiary" Color="#6E6E73"/>
  <SolidColorBrush x:Key="Group" Color="#2C2C2E"/>
  <SolidColorBrush x:Key="Separator" Color="#3A3A3C"/>
  <LinearGradientBrush x:Key="Brand" StartPoint="0,0" EndPoint="1,1">
    <GradientStop Color="#8B5CF6" Offset="0"/><GradientStop Color="#3B82F6" Offset="0.55"/><GradientStop Color="#06B6D4" Offset="1"/>
  </LinearGradientBrush>

  <!-- bouton par défaut macOS : bleu, reflet en haut -->
  <Style x:Key="Primary" TargetType="Button">
    <Setter Property="Foreground" Value="White"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="FontWeight" Value="Medium"/>
    <Setter Property="Height" Value="28"/>
    <Setter Property="MinWidth" Value="96"/>
    <Setter Property="Padding" Value="16,0"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="bd" CornerRadius="7" BorderBrush="#33FFFFFF" BorderThickness="0,1,0,0" Padding="{TemplateBinding Padding}">
            <Border.Background>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#2E95FF" Offset="0"/><GradientStop Color="#0A7AF2" Offset="1"/></LinearGradientBrush>
            </Border.Background>
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.8"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.35"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- bouton poussoir macOS (sombre) -->
  <Style x:Key="Push" TargetType="Button">
    <Setter Property="Foreground" Value="#F5F5F7"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Height" Value="28"/>
    <Setter Property="MinWidth" Value="80"/>
    <Setter Property="Padding" Value="14,0"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="bd" CornerRadius="7" Background="#4A4A4E" BorderBrush="#24FFFFFF" BorderThickness="0,1,0,0" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#545458"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#636366"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- lien texte bleu (« Afficher les détails ») -->
  <Style x:Key="Link" TargetType="Button">
    <Setter Property="Foreground" Value="#0A84FF"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button"><ContentPresenter/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- feux de fenêtre -->
  <Style x:Key="Light" TargetType="Button">
    <Setter Property="Width" Value="12"/>
    <Setter Property="Height" Value="12"/>
    <Setter Property="Margin" Value="0,0,8,0"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid>
            <Ellipse Fill="{TemplateBinding Background}" Stroke="#26000000" StrokeThickness="0.5"/>
            <TextBlock x:Name="g" Text="{TemplateBinding Content}" FontFamily="Segoe MDL2 Assets" FontSize="6.5" Foreground="#99000000"
                       HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="g" Property="Opacity" Value="1"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="Field" TargetType="TextBox">
    <Setter Property="Foreground" Value="#F5F5F7"/>
    <Setter Property="CaretBrush" Value="#F5F5F7"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Height" Value="26"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="bd" CornerRadius="6" Background="#1C1C1E" BorderBrush="#48484A" BorderThickness="1">
            <ScrollViewer x:Name="PART_ContentHost" Margin="7,0" VerticalAlignment="Center"
                          HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True">
              <Setter TargetName="bd" Property="BorderBrush" Value="#0A84FF"/><Setter TargetName="bd" Property="BorderThickness" Value="2"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- barres de défilement superposées, fines -->
  <Style TargetType="ScrollBar">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Track x:Name="PART_Track" IsDirectionReversed="True">
            <Track.Thumb>
              <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#59FFFFFF" Margin="2"/></ControlTemplate></Thumb.Template></Thumb>
            </Track.Thumb>
          </Track>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="Orientation" Value="Vertical"><Setter Property="Width" Value="10"/><Setter Property="MinWidth" Value="10"/></Trigger>
      <Trigger Property="Orientation" Value="Horizontal"><Setter Property="Height" Value="0"/><Setter Property="MinHeight" Value="0"/></Trigger>
    </Style.Triggers>
  </Style>
</ResourceDictionary>
'@

function ConvertFrom-Xaml([string]$xaml) { return [Windows.Markup.XamlReader]::Parse($xaml) }
$Theme = ConvertFrom-Xaml $ThemeXaml
$Logo = ConvertFrom-Xaml ([IO.File]::ReadAllText((Join-Path $InstallerDir 'assets\logo.xaml')))
function Esc([string]$s) { return [Security.SecurityElement]::Escape($s) }
function Brush([string]$hex) { return New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)) }
# Le thème est injecté dans <Window.Resources> avant l'analyse : les StaticResource sont résolues au chargement.
$ThemeInner = $ThemeXaml -replace '(?s)^\s*<ResourceDictionary[^>]*>', '<ResourceDictionary>'
function Add-Theme([string]$xaml) { return ($xaml -replace '(<Window [^>]*>)', ('$1<Window.Resources>' + $ThemeInner + '</Window.Resources>')) }

# =================================================================== fenêtre principale ===
$MainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="vphone Installer" Width="1000" Height="700" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="CanMinimize"
        FontFamily="SF Pro Text, Segoe UI Variable Text, Segoe UI" FontSize="13" Foreground="#F5F5F7"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Border x:Name="Shell" Margin="22" CornerRadius="12" Background="#1E1E20" BorderBrush="#000000" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="10" Direction="270" Opacity="0.55" Color="#000000"/></Border.Effect>
    <Border CornerRadius="11" BorderBrush="#1AFFFFFF" BorderThickness="1" ClipToBounds="True">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="232"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <!-- barre latérale (liste source, translucide) -->
      <Border Grid.Column="0" CornerRadius="11,0,0,11" BorderBrush="#000000" BorderThickness="0,0,1,0" x:Name="Sidebar">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#2B2833" Offset="0"/><GradientStop Color="#252529" Offset="0.5"/><GradientStop Color="#232326" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Grid Margin="10,0,10,14">
          <Grid.RowDefinitions><RowDefinition Height="52"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <StackPanel x:Name="Lights" Orientation="Horizontal" Margin="10,0,0,0" VerticalAlignment="Center">
            <Button x:Name="BtnX" Style="{StaticResource Light}" Background="#FF5F57" Content="&#xE8BB;"/>
            <Button x:Name="BtnMin" Style="{StaticResource Light}" Background="#FEBC2E" Content="&#xE921;"/>
            <Button Style="{StaticResource Light}" Background="#4A4A4E" IsEnabled="False"/>
          </StackPanel>
          <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="8,4,0,18">
            <Image x:Name="LogoImg" Width="30" Height="30" VerticalAlignment="Center"/>
            <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
              <TextBlock FontSize="14" FontWeight="SemiBold" Foreground="#F5F5F7">vphone Installer</TextBlock>
              <TextBlock x:Name="VersionText" FontSize="11" Foreground="#98989D"/>
            </StackPanel>
          </StackPanel>
          <StackPanel Grid.Row="2">
            <TextBlock Text="Étapes" FontSize="11" FontWeight="SemiBold" Foreground="#6E6E73" Margin="10,0,0,6"/>
            <StackPanel x:Name="StepList"/>
          </StackPanel>
          <TextBlock Grid.Row="3" FontSize="11" Foreground="#6E6E73" TextWrapping="Wrap" Margin="10,0,6,0">iOS est téléchargé chez Apple, sur votre PC. Rien n'est redistribué.</TextBlock>
        </Grid>
      </Border>

      <!-- contenu -->
      <Grid Grid.Column="1">
        <Grid.RowDefinitions><RowDefinition Height="52"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <!-- barre d'outils unifiée -->
        <Border x:Name="TitleBar" Background="#1E1E20" BorderBrush="#000000" BorderThickness="0,0,0,1">
          <DockPanel Margin="22,0,18,0">
            <TextBlock x:Name="ToolbarTitle" FontSize="15" FontWeight="Bold" VerticalAlignment="Center" Text="Bienvenue"/>
            <TextBlock x:Name="ToolbarSub" FontSize="12" Foreground="#98989D" VerticalAlignment="Center" HorizontalAlignment="Right"/>
          </DockPanel>
        </Border>

        <!-- page 1 : accueil -->
        <ScrollViewer x:Name="PageWelcome" Grid.Row="1" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="28,22,28,20">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Image x:Name="HeroLogo" Width="40" Height="40" VerticalAlignment="Top" Margin="0,3,0,0"/>
              <StackPanel Grid.Column="1" Margin="14,0,0,0">
                <TextBlock FontSize="22" FontWeight="Bold">Votre iPhone virtuel, en un clic</TextBlock>
                <TextBlock FontSize="13" Foreground="#98989D" TextWrapping="Wrap" Margin="0,5,0,0">L'assistant installe WSL2, construit iOS 27 à partir du firmware d'Apple et installe l'émulateur. Comptez plusieurs heures, presque uniquement de l'attente : vous pouvez fermer la fenêtre, tout reprend où ça s'était arrêté.</TextBlock>
              </StackPanel>
            </Grid>

            <TextBlock Text="Emplacement" FontSize="13" FontWeight="SemiBold" Margin="2,22,0,7"/>
            <Border CornerRadius="10" Background="#2C2C2E" BorderBrush="#14FFFFFF" BorderThickness="1">
              <StackPanel>
                <Grid Margin="14,10">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="190"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Dossier d'installation"/>
                    <TextBlock Text="Environ 100 Go libres" FontSize="11" Foreground="#98989D"/>
                  </StackPanel>
                  <TextBox x:Name="TbDir" Grid.Column="1" Style="{StaticResource Field}" Margin="0,0,10,0"/>
                  <Button x:Name="BtnDir" Grid.Column="2" Style="{StaticResource Push}" Content="Choisir…"/>
                </Grid>
                <Border Height="1" Background="#3A3A3C" Margin="14,0,0,0"/>
                <Grid Margin="14,10">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="190"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Firmwares déjà téléchargés"/>
                    <TextBlock Text="Facultatif · fichiers .ipsw" FontSize="11" Foreground="#98989D"/>
                  </StackPanel>
                  <TextBox x:Name="TbFw" Grid.Column="1" Style="{StaticResource Field}" Margin="0,0,10,0"/>
                  <Button x:Name="BtnFw" Grid.Column="2" Style="{StaticResource Push}" Content="Choisir…"/>
                </Grid>
              </StackPanel>
            </Border>

            <DockPanel Margin="2,22,2,7">
              <TextBlock Text="Déjà présent sur ce PC" FontSize="13" FontWeight="SemiBold"/>
              <TextBlock x:Name="ReuseSummary" FontSize="12" Foreground="#98989D" HorizontalAlignment="Right"/>
            </DockPanel>
            <Border CornerRadius="10" Background="#2C2C2E" BorderBrush="#14FFFFFF" BorderThickness="1">
              <StackPanel x:Name="ReuseList"/>
            </Border>

            <DockPanel Margin="2,22,2,7">
              <TextBlock Text="Compatibilité de ce PC" FontSize="13" FontWeight="SemiBold"/>
              <TextBlock x:Name="CheckSummary" FontSize="12" Foreground="#98989D" HorizontalAlignment="Right"/>
            </DockPanel>
            <Border CornerRadius="10" Background="#2C2C2E" BorderBrush="#14FFFFFF" BorderThickness="1">
              <StackPanel x:Name="CheckList"/>
            </Border>
          </StackPanel>
        </ScrollViewer>

        <!-- page 2 : progression -->
        <Grid x:Name="PageProgress" Grid.Row="1" Margin="28,22,28,12" Visibility="Collapsed">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Border CornerRadius="10" Background="#2C2C2E" BorderBrush="#14FFFFFF" BorderThickness="1" Padding="18,16">
            <StackPanel>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <Grid x:Name="Spinner" Width="18" Height="18" VerticalAlignment="Top" Margin="0,2,12,0">
                  <Path Data="M9,1.5 A7.5,7.5 0 1 1 1.5,9" Stroke="#98989D" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                        RenderTransformOrigin="0.5,0.5">
                    <Path.RenderTransform><RotateTransform x:Name="SpinRot"/></Path.RenderTransform>
                  </Path>
                </Grid>
                <TextBlock x:Name="ErrIcon" Text="&#xEA39;" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="#FF453A" Margin="0,1,12,0" Visibility="Collapsed"/>
                <StackPanel Grid.Column="1">
                  <TextBlock x:Name="StepText" FontSize="14" FontWeight="SemiBold" TextWrapping="Wrap">Préparation…</TextBlock>
                  <TextBlock x:Name="ElapsedText" FontSize="12" Foreground="#98989D" Margin="0,3,0,0"/>
                </StackPanel>
                <TextBlock x:Name="PctText" Grid.Column="2" FontSize="22" FontWeight="SemiBold" Foreground="#F5F5F7" Text="0 %" Margin="14,-3,0,0"/>
              </Grid>
              <Grid Margin="0,14,0,0" Height="6">
                <Border x:Name="Track" CornerRadius="3" Background="#48484A"/>
                <Border x:Name="Fill" CornerRadius="3" HorizontalAlignment="Left" Width="0" ClipToBounds="True">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#0A84FF" Offset="0"/><GradientStop Color="#40A0FF" Offset="1"/></LinearGradientBrush>
                  </Border.Background>
                  <Rectangle x:Name="Shimmer" Width="120" HorizontalAlignment="Left">
                    <Rectangle.Fill>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                        <GradientStop Color="#00FFFFFF" Offset="0"/><GradientStop Color="#55FFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="1"/>
                      </LinearGradientBrush>
                    </Rectangle.Fill>
                    <Rectangle.RenderTransform><TranslateTransform x:Name="ShimmerX" X="-120"/></Rectangle.RenderTransform>
                  </Rectangle>
                </Border>
              </Grid>
              <TextBlock x:Name="LiveText" FontSize="11.5" Foreground="#98989D" Margin="0,10,0,0" TextWrapping="Wrap">Vous pouvez fermer cette fenêtre : la construction continue en arrière-plan.</TextBlock>
            </StackPanel>
          </Border>

          <DockPanel Grid.Row="1" Margin="2,20,2,7">
            <TextBlock Text="Détails" FontSize="13" FontWeight="SemiBold"/>
            <Button x:Name="BtnLogs" Style="{StaticResource Link}" HorizontalAlignment="Right" Content="Afficher dans l'Explorateur"/>
          </DockPanel>
          <Border Grid.Row="2" CornerRadius="10" Background="#141416" BorderBrush="#14FFFFFF" BorderThickness="1">
            <TextBox x:Name="LogBox" Background="Transparent" BorderThickness="0" Foreground="#C7C7CC" IsReadOnly="True"
                     FontFamily="SF Mono, Cascadia Mono, Consolas" FontSize="11.5" Padding="12,10" TextWrapping="NoWrap"
                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Hidden"/>
          </Border>
        </Grid>

        <!-- page 3 : terminé -->
        <Grid x:Name="PageDone" Grid.Row="1" Visibility="Collapsed">
          <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="520">
            <Grid Width="72" Height="72" HorizontalAlignment="Center">
              <Image x:Name="DoneLogo" Width="72" Height="72"/>
              <Grid Width="26" Height="26" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-5,-5">
                <Ellipse Fill="#1E1E20"/><Ellipse Fill="#30D158" Margin="2.5"/>
                <TextBlock Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="10" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
            </Grid>
            <TextBlock FontSize="22" FontWeight="Bold" HorizontalAlignment="Center" Margin="0,20,0,0">Votre iPhone est prêt</TextBlock>
            <TextBlock x:Name="DoneText" FontSize="13" Foreground="#98989D" TextWrapping="Wrap" TextAlignment="Center" Margin="0,8,0,0"/>
            <TextBlock x:Name="DonePath" FontFamily="SF Mono, Cascadia Mono, Consolas" FontSize="12" Foreground="#6E6E73" HorizontalAlignment="Center" Margin="0,12,0,0"/>
          </StackPanel>
        </Grid>

        <!-- barre du bas : boutons alignés à droite, comme une feuille macOS -->
        <Border Grid.Row="2" BorderBrush="#000000" BorderThickness="0,1,0,0" Background="#232326" CornerRadius="0,0,11,0">
          <Grid Margin="22,12">
            <StackPanel x:Name="FooterLeft" Orientation="Horizontal">
              <Button x:Name="BtnRecheck" Style="{StaticResource Push}" Content="Vérifier à nouveau"/>
              <Button x:Name="BtnFolder" Style="{StaticResource Push}" Content="Ouvrir le dossier" Visibility="Collapsed"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
              <Button x:Name="BtnClose" Style="{StaticResource Push}" Content="Fermer" Margin="0,0,10,0" Visibility="Collapsed"/>
              <Button x:Name="BtnRetry" Style="{StaticResource Primary}" Content="Réessayer" Visibility="Collapsed"/>
              <Button x:Name="BtnInstall" Style="{StaticResource Primary}" Content="Installer"/>
              <Button x:Name="BtnLaunch" Style="{StaticResource Primary}" Content="Lancer l'iPhone" Visibility="Collapsed"/>
            </StackPanel>
          </Grid>
        </Border>
      </Grid>
    </Grid>
    </Border>
  </Border>
</Window>
'@

$win = ConvertFrom-Xaml (Add-Theme $MainXaml)
$ui = @{}
foreach ($n in 'Shell','Sidebar','LogoImg','HeroLogo','DoneLogo','StepList','VersionText','TitleBar','ToolbarTitle','ToolbarSub',
               'BtnMin','BtnX','PageWelcome','TbDir','BtnDir','TbFw','BtnFw','CheckSummary','CheckList','BtnRecheck','BtnInstall',
               'ReuseSummary','ReuseList',
               'PageProgress','Spinner','SpinRot','ErrIcon','StepText','ElapsedText','PctText','Track','Fill','Shimmer','ShimmerX',
               'LiveText','BtnLogs','LogBox','PageDone','DoneText','DonePath','BtnFolder','BtnClose','BtnRetry','BtnLaunch') {
    $ui[$n] = $win.FindName($n)
}
foreach ($img in 'LogoImg', 'HeroLogo', 'DoneLogo') { $ui[$img].Source = $Logo }
$ui.VersionText.Text = "Version $AppVersion · open source"
$pngIcon = Join-Path $InstallerDir 'assets\logo-256.png'
if (Test-Path -LiteralPath $pngIcon) { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$pngIcon) }

# Déplacer la fenêtre par la barre d'outils ou le haut de la barre latérale.
$drag = { param($s, $e) if ($e.ButtonState -eq 'Pressed' -and -not ($e.OriginalSource -is [Windows.Controls.Primitives.ButtonBase])) { try { $win.DragMove() } catch { } } }
$ui.TitleBar.Add_MouseLeftButtonDown($drag)
$ui.Sidebar.Add_MouseLeftButtonDown($drag)
$ui.BtnMin.Add_Click({ $win.WindowState = 'Minimized' })
$ui.BtnX.Add_Click({ $win.Close() })

# ================================================================= alerte façon macOS ===
function Show-Ask([string]$title, [string]$text, [string]$yes, [string]$no) {
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="300" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" FontFamily="SF Pro Text, Segoe UI Variable Text, Segoe UI" Foreground="#F5F5F7">
  <Border Margin="20" CornerRadius="12" Background="#2C2C2E" BorderBrush="#26FFFFFF" BorderThickness="1" Padding="18,20,18,16">
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="8" Direction="270" Opacity="0.6"/></Border.Effect>
    <StackPanel>
      <Image x:Name="Ico" Width="40" Height="40" HorizontalAlignment="Center"/>
      <TextBlock FontSize="13" FontWeight="Bold" TextAlignment="Center" TextWrapping="Wrap" Margin="0,12,0,0" Text="$(Esc $title)"/>
      <TextBlock FontSize="11.5" Foreground="#C7C7CC" TextAlignment="Center" TextWrapping="Wrap" Margin="0,6,0,0" Text="$(Esc $text)"/>
      <Grid Margin="0,18,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/></Grid.ColumnDefinitions>
        <Button x:Name="No" Style="{StaticResource Push}" Content="$(Esc $no)" MinWidth="0"/>
        <Button x:Name="Yes" Grid.Column="2" Style="{StaticResource Primary}" Content="$(Esc $yes)" MinWidth="0" IsDefault="True"/>
      </Grid>
    </StackPanel>
  </Border>
</Window>
"@
    $d = ConvertFrom-Xaml (Add-Theme $x)
    $d.FindName('Ico').Source = $Logo
    if ($win.IsVisible) { $d.Owner = $win } else { $d.WindowStartupLocation = 'CenterScreen' }
    $d.FindName('Yes').Add_Click({ $d.DialogResult = $true })
    $d.FindName('No').Add_Click({ $d.DialogResult = $false })
    $d.Add_MouseLeftButtonDown({ try { $d.DragMove() } catch { } })
    return [bool]$d.ShowDialog()
}

# ============================================================ barre latérale : étapes ===
$Phases = @(
    @{ key = 'check';   title = 'Vérifications' },
    @{ key = 'wsl';     title = 'WSL2' },
    @{ key = 'ubuntu';  title = 'Ubuntu dédié' },
    @{ key = 'tools';   title = 'Outils de build' },
    @{ key = 'ios';     title = 'Firmware iOS' },
    @{ key = 'install'; title = 'Installation d''iOS' },
    @{ key = 'boot';    title = 'Premier démarrage' },
    @{ key = 'ready';   title = 'Prêt' }
)
$PhaseUi = @{}
for ($i = 0; $i -lt $Phases.Count; $i++) {
    $p = $Phases[$i]
    $el = ConvertFrom-Xaml @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        x:Name="Row" CornerRadius="6" Padding="10,6" Margin="0,1">
  <StackPanel Orientation="Horizontal">
    <TextBlock x:Name="Ico" FontFamily="Segoe MDL2 Assets" FontSize="13" Width="18" VerticalAlignment="Center" TextAlignment="Center"/>
    <TextBlock x:Name="Title" Text="$(Esc $p.title)" FontSize="13" Margin="9,0,0,0" VerticalAlignment="Center"/>
  </StackPanel>
</Border>
"@
    [void]$ui.StepList.Children.Add($el)
    $PhaseUi[$p.key] = @{ Row = $el; Ico = $el.FindName('Ico'); Title = $el.FindName('Title'); Index = $i }
}
$script:CurrentPhase = 'check'
function Set-Phase([string]$key, [string]$state = 'active') {
    # state : active | error | done. Les phases avant $key sont faites.
    $script:CurrentPhase = $key
    $idx = $PhaseUi[$key].Index
    foreach ($k in $PhaseUi.Keys) {
        $u = $PhaseUi[$k]
        $u.Row.Background = $null
        $u.Title.Foreground = Brush '#F5F5F7'; $u.Title.FontWeight = 'Normal'
        if ($u.Index -lt $idx -or ($u.Index -eq $idx -and $state -eq 'done')) {
            $u.Ico.Text = [string][char]0xEC61; $u.Ico.Foreground = Brush '#30D158'
        } elseif ($u.Index -eq $idx) {
            if ($state -eq 'error') {
                $u.Ico.Text = [string][char]0xEA39; $u.Ico.Foreground = Brush '#FF453A'
                $u.Row.Background = Brush '#3AFF453A'
            } else {
                $u.Ico.Text = [string][char]0xEA3B; $u.Ico.Foreground = Brush '#FFFFFF'
                $u.Row.Background = Brush '#0A6CDB'; $u.Title.FontWeight = 'SemiBold'
            }
        } else {
            $u.Ico.Text = [string][char]0xEA3A; $u.Ico.Foreground = Brush '#6E6E73'
            $u.Title.Foreground = Brush '#98989D'
        }
    }
}
function Get-PhaseFor([string]$stepKey, [int]$pct) {
    switch ($stepKey) {
        'wsl' { return 'wsl' }
        { $_ -in 'import', 'distro', 'prepare', 'restart', 'backend' } { return 'ubuntu' }
        'build' {
            if ($pct -lt 28) { return 'tools' }
            if ($pct -lt 57) { return 'ios' }
            if ($pct -lt 76) { return 'install' }
            return 'boot'
        }
        default { return 'ready' }
    }
}

# ======================================================== vérifications (liste groupée) ===
# Icône de catégorie : carré arrondi coloré, comme dans les Réglages de macOS.
$CheckIcon = @{
    'Windows'         = @(0xE770, '#0A84FF', '#0060DF'); 'Mémoire'         = @(0xE81E, '#30D158', '#1FA347')
    'Processeur'      = @(0xE945, '#FF9F0A', '#E07800'); 'Virtualisation'  = @(0xE713, '#8E8E93', '#636366')
    'Carte graphique' = @(0xE7F4, '#BF5AF2', '#9338C9'); 'Espace disque'   = @(0xEDA2, '#64D2FF', '#2FA8E0')
    'WSL2'            = @(0xE756, '#5E5CE6', '#4240C4'); 'Firmware iOS'    = @(0xE8EA, '#FF375F', '#D91A45')
    'iPhone virtuel'  = @(0xE8EA, '#0A84FF', '#0060DF'); 'Outils de build' = @(0xE90F, '#FF9F0A', '#E07800')
    'Ubuntu (WSL)'    = @(0xE756, '#FF7A45', '#E0561F'); 'Firmware cloudOS' = @(0xE753, '#64D2FF', '#2FA8E0')
    'vphone-windows'  = @(0xE7F8, '#BF5AF2', '#9338C9'); 'Recherche'       = @(0xE721, '#8E8E93', '#636366')
}
function New-CheckRow($c, [bool]$last) {
    $col = switch ($c.Level) { 'ok' { '#30D158' } 'warn' { '#FF9F0A' } 'reuse' { '#0A84FF' } 'todo' { '#8E8E93' } 'wait' { '#8E8E93' } default { '#FF453A' } }
    $lbl = switch ($c.Level) { 'ok' { 'OK' } 'warn' { 'Attention' } 'reuse' { 'Réutilisé' } 'todo' { 'À faire' } 'wait' { '' } default { 'Bloquant' } }
    $sg  = switch ($c.Level) { 'ok' { '&#xEC61;' } 'warn' { '&#xE7BA;' } 'reuse' { '&#xE73E;' } 'todo' { '&#xE896;' } 'wait' { '&#xE916;' } default { '&#xEA39;' } }
    $ic = if ($CheckIcon.ContainsKey($c.Name)) { $CheckIcon[$c.Name] } else { @(0xE946, '#8E8E93', '#636366') }
    $sep = if ($last) { '' } else { '<Border Height="1" Background="#3A3A3C" Margin="56,0,0,0" VerticalAlignment="Bottom" Grid.ColumnSpan="3"/>' }
    return ConvertFrom-Xaml @"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" ToolTip="$(Esc $c.Detail)">
  <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Width="28" Height="28" CornerRadius="7" Margin="14,9,14,9" VerticalAlignment="Top">
    <Border.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="$($ic[1])" Offset="0"/><GradientStop Color="$($ic[2])" Offset="1"/></LinearGradientBrush>
    </Border.Background>
    <TextBlock Text="$('&#x{0:X};' -f $ic[0])" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Border>
  <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,8,12,8">
    <TextBlock Text="$(Esc $c.Name)" FontSize="13" Foreground="#F5F5F7"/>
    <TextBlock Text="$(Esc $c.Detail)" FontSize="11.5" Foreground="#98989D" TextWrapping="Wrap" Margin="0,1,0,0"/>
  </StackPanel>
  <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,16,0">
    <TextBlock Text="$lbl" FontSize="12" Foreground="#98989D" VerticalAlignment="Center"/>
    <TextBlock Text="$sg" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="$col" Margin="7,0,0,0" VerticalAlignment="Center"/>
  </StackPanel>
  $sep
</Grid>
"@
}
function Set-Rows($panel, $rows) {
    $panel.Children.Clear()
    for ($i = 0; $i -lt $rows.Count; $i++) { [void]$panel.Children.Add((New-CheckRow $rows[$i] ($i -eq $rows.Count - 1))) }
}
# Vérifications en deux temps : la recherche de ce qui existe (sondes WSL, 10 à 20 s) tourne sans
# bloquer la fenêtre ; les listes sont remplies quand elle a fini.
$planTimer = New-Object Windows.Threading.DispatcherTimer
$planTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$planTimer.Add_Tick({ if (Test-PlanReady) { $planTimer.Stop(); Show-Checks } })
function Update-Checks {
    $script:State.installDir = $ui.TbDir.Text.Trim()
    $script:State.firmwareDir = $ui.TbFw.Text.Trim()
    $ui.BtnInstall.IsEnabled = $false
    $ui.ReuseSummary.Text = ''; $ui.CheckSummary.Text = ''
    $wait = [pscustomobject]@{ Name = 'Recherche'; Level = 'wait'; Detail = "Recherche de ce qui est déjà installé ou téléchargé (WSL, outils, firmwares, vphone-windows)…" }
    Set-Rows $ui.ReuseList @($wait)
    $ui.CheckList.Children.Clear()
    $script:Plan = $null
    Start-Plan
    $planTimer.Start()
}
function Show-Checks {
    $win.Cursor = [Windows.Input.Cursors]::Wait
    try {
        if (-not $script:Plan) { [void](Complete-Plan) }
        $reuse = @(Get-Reuse)
        $checks = @(Get-Checks $script:State.installDir)
    } finally { $win.Cursor = $null }
    Set-Rows $ui.ReuseList $reuse
    $n = @($reuse | Where-Object { $_.Level -eq 'reuse' }).Count
    $ui.ReuseSummary.Text = if ($n) { "$n élément(s) réutilisé(s)" } else { 'rien à réutiliser : installation complète' }
    Set-Rows $ui.CheckList $checks
    $fails = @($checks | Where-Object { $_.Level -eq 'fail' }).Count
    $warns = @($checks | Where-Object { $_.Level -eq 'warn' }).Count
    $ui.CheckSummary.Text = if ($fails) { "$fails point(s) bloquant(s)" } elseif ($warns) { "Prêt · $warns avertissement(s)" } else { 'Tout est prêt' }
    $ui.BtnInstall.IsEnabled = ($fails -eq 0)
}
function Select-Folder([string]$desc) {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = $desc
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.SelectedPath }
    return $null
}
$ui.BtnRecheck.Add_Click({ Update-Checks })
$ui.BtnDir.Add_Click({ $p = Select-Folder "Dossier d'installation (prévoir environ 100 Go libres)"; if ($p) {
    # Un dossier déjà nommé vphone (ou contenant une installation) est pris tel quel.
    $ui.TbDir.Text = if ((Split-Path -Leaf $p) -eq 'vphone' -or (Test-Path -LiteralPath (Join-Path $p 'logs')) -or (Test-Path -LiteralPath (Join-Path $p 'vm'))) { $p } else { Join-Path $p 'vphone' }
    Update-Checks } })
$ui.BtnFw.Add_Click({ $p = Select-Folder 'Dossier contenant iPhone17,3_27.0.1_24A446_Restore.ipsw (et cloudOS*.ipsw)'; if ($p) { $ui.TbFw.Text = $p; Update-Checks } })

# ========================================================================= pages ===
function Show-Page([string]$name) {
    foreach ($p in 'PageWelcome', 'PageProgress', 'PageDone') {
        $ui[$p].Visibility = if ($p -eq $name) { 'Visible' } else { 'Collapsed' }
    }
    $vis = @{ BtnRecheck = 'PageWelcome'; BtnInstall = 'PageWelcome'; BtnClose = 'PageProgress'; BtnFolder = 'PageDone'; BtnLaunch = 'PageDone' }
    foreach ($b in $vis.Keys) { $ui[$b].Visibility = if ($vis[$b] -eq $name) { 'Visible' } else { 'Collapsed' } }
    $ui.BtnRetry.Visibility = 'Collapsed'
    switch ($name) {
        'PageWelcome'  { $ui.ToolbarTitle.Text = 'Bienvenue'; $ui.ToolbarSub.Text = 'iOS 27 · iPhone 16 · vphone-windows'; Set-Phase 'check' }
        'PageProgress' { $ui.ToolbarTitle.Text = 'Installation'; $ui.ToolbarSub.Text = '' }
        'PageDone'     { $ui.ToolbarTitle.Text = 'Terminé'; $ui.ToolbarSub.Text = '' }
    }
}
$script:ShownPct = 0
function Set-Progress([int]$pct) {
    $pct = [math]::Max(0, [math]::Min(100, $pct))
    $ui.PctText.Text = "$pct %"
    $w = $ui.Track.ActualWidth
    if ($w -gt 0) { $ui.Fill.Width = [math]::Max(6, $w * $pct / 100) }
    $script:ShownPct = $pct
}
$ui.Track.Add_SizeChanged({ Set-Progress $script:ShownPct })

# animations : reflet de la barre et indicateur d'activité
$shimmer = New-Object Windows.Media.Animation.DoubleAnimation(-120, 800, [TimeSpan]::FromSeconds(2.0))
$shimmer.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
$ui.ShimmerX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $shimmer)
$spin = New-Object Windows.Media.Animation.DoubleAnimation(0, 360, [TimeSpan]::FromSeconds(0.9))
$spin.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
$ui.SpinRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $spin)

function Set-Live([string]$mode) {
    if ($mode -eq 'run') {
        $ui.Spinner.Visibility = 'Visible'; $ui.ErrIcon.Visibility = 'Collapsed'; $ui.Shimmer.Visibility = 'Visible'
        $ui.StepText.Foreground = Brush '#F5F5F7'
        $ui.LiveText.Text = 'Vous pouvez fermer cette fenêtre : la construction continue en arrière-plan.'
    } else {
        $ui.Spinner.Visibility = 'Collapsed'; $ui.ErrIcon.Visibility = 'Visible'; $ui.Shimmer.Visibility = 'Collapsed'
        $ui.StepText.Foreground = Brush '#FF6961'
        $ui.LiveText.Text = '« Réessayer » reprend à la dernière étape réussie : rien n''est refait inutilement.'
    }
}

# ==================================================================== machine à étapes ===
$script:StepIndex = 0
$script:Proc = $null
$script:Attached = $false
$script:Started = Get-Date
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)

function Set-Failed([string]$msg) {
    $timer.Stop()
    Set-Live 'error'
    $ui.StepText.Text = $msg
    $ui.BtnRetry.Visibility = 'Visible'
    $ui.ToolbarTitle.Text = 'Installation interrompue'
    Set-Phase $script:CurrentPhase 'error'
    $script:State.phase = 'failed'; Save-State
}
function Start-Steps {
    Show-Page 'PageProgress'
    Set-Live 'run'
    if (-not $script:Plan) {
        # Reprise (après un redémarrage, ou assistant rouvert) : on refait l'inventaire.
        $ui.StepText.Text = 'Recherche de ce qui est déjà installé…'
        $win.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::Render)
        [void](Get-Plan)
    }
    Set-BuildTarget; Save-State
    $script:LogTail.Clear()
    Write-Note "Vérification des étapes : chacune est sautée si elle est déjà faite (✓), sinon lancée (→)."
    Show-Notes
    try { [void](New-Item -ItemType Directory -Force -Path (Get-Paths).logs) }   # les journaux des étapes y sont redirigés
    catch { Set-Failed "Impossible de créer $((Get-Paths).logs) : $($_.Exception.Message)"; return }
    $script:StepIndex = 0; $script:Proc = $null; $script:Attached = $false
    $script:BuildResult = $null
    $script:State.phase = 'running'; Save-State
    $timer.Start()
    Step-Machine
}
function Update-Elapsed {
    $el = (Get-Date) - $script:Started
    $ui.ElapsedText.Text = '{0:%h} h {0:mm} min depuis l''ouverture de l''assistant' -f $el
}
function Update-BuildView {
    $P = Get-Paths
    Read-BuildLog (Join-Path $P.logs 'build.log')
    if ($script:BuildText) { $ui.StepText.Text = $script:BuildText }
    Set-Progress ([math]::Max(1, [math]::Min(97, $script:BuildPct)))
    Set-Phase (Get-PhaseFor 'build' $script:BuildPct)
    Update-Elapsed
    $atEnd = ($ui.LogBox.VerticalOffset + $ui.LogBox.ViewportHeight) -ge ($ui.LogBox.ExtentHeight - 4)
    $ui.LogBox.Text = ($script:LogTail.ToArray() -join "`n")
    if ($atEnd) { $ui.LogBox.ScrollToEnd() }
}
function Show-Notes {
    $ui.LogBox.Text = ($script:LogTail.ToArray() -join "`n")
    $ui.LogBox.ScrollToEnd()
}
function Step-Machine {
    try {
        while ($script:StepIndex -lt $Steps.Count) {
            $s = $Steps[$script:StepIndex]
            if ($s.Key -eq 'build' -and ($script:Proc -or $script:Attached)) {
                Update-BuildView
                if ($script:BuildResult -eq 'failed') { throw "La construction s'est arrêtée : $($script:BuildMessage)" }
                $exited = $script:Proc -and $script:Proc.HasExited
                if ($script:BuildResult -eq 'done' -and ($exited -or $script:Attached)) {
                    $script:Proc = $null; $script:Attached = $false; $script:StepIndex++; continue
                }
                if ($exited) { throw "La construction s'est arrêtée sans message (code $($script:Proc.ExitCode)). Voir build.log." }
                if ($script:Attached) {
                    $alive = Invoke-HiddenWait 'wsl.exe' (Wsl-Args $BuildUser 'pgrep -f [v]phone-build.sh >/dev/null')
                    if ($alive -ne 0 -and $script:BuildResult -ne 'done') {
                        $script:Attached = $false   # le build suivi s'est arrêté : on en relance un (reprise)
                        $script:Proc = & $s.Run
                        if ($script:Proc -eq 'attach') { $script:Proc = $null; $script:Attached = $true }
                    }
                }
                return
            }
            if ($script:Proc) {
                Update-Elapsed
                if (-not $script:Proc.HasExited) { return }
                $code = $script:Proc.ExitCode
                $script:Proc = $null
                if ($null -ne $code -and $code -ne 0) { throw "Étape « $($s.Text) » : échec (code $code). Voir le dossier des journaux." }
                if ($s.ContainsKey('After')) { & $s.After }
                Show-Notes
                $script:StepIndex++; continue
            }
            $ui.StepText.Text = $s.Text
            Set-Phase (Get-PhaseFor $s.Key $script:BuildPct)
            if ($s.Key -ne 'build') { Set-Progress ([math]::Max($script:ShownPct, $s.Pct)) }
            $script:State.step = $s.Key; Save-State
            $r = & $s.Run
            Show-Notes
            if ($r -eq 'stop') { $timer.Stop(); $win.Close(); return }
            if ($r -eq 'attach') { $script:Attached = $true; return }
            if ($r) { $script:Proc = $r; return }
            $script:StepIndex++
        }
        $timer.Stop()
        $script:State.phase = 'done'; Save-State
        Show-Done
    } catch {
        Set-Failed $_.Exception.Message
    }
}
function Show-Done {
    $P = Get-Paths
    $ui.DoneText.Text = "Le premier démarrage prend environ une minute (plus sur un processeur ancien). Vous le retrouverez ensuite dans le menu Démarrer : « vphone-windows »."
    $ui.DonePath.Text = $P.vmFolder
    Set-Progress 100
    Set-Phase 'ready' 'done'
    Show-Page 'PageDone'
}
$timer.Add_Tick({ Step-Machine })

$ui.BtnRetry.Add_Click({ Start-Steps })
$ui.BtnClose.Add_Click({ $win.Close() })
$ui.BtnLogs.Add_Click({ $d = Join-Path $script:State.installDir 'logs'; if (Test-Path -LiteralPath $d) { Start-Process explorer.exe $d } })
$ui.BtnFolder.Add_Click({ $P = Get-Paths; if (Test-Path -LiteralPath $P.vmFolder) { Start-Process explorer.exe $P.vmFolder } })
$ui.BtnLaunch.Add_Click({
    $cmd = Find-VphoneWindows
    if (-not $cmd) { [void](Show-Ask 'vphone-windows est introuvable' "L'émulateur n'est pas installé. Relancez l'assistant pour l'installer." 'OK' 'Fermer'); return }
    $P = Get-Paths
    Start-Process -FilePath $cmd -ArgumentList @('-VM', "`"$($P.vmFolder)`"") -WindowStyle Hidden
})
$ui.BtnInstall.Add_Click({
    $script:State.installDir = $ui.TbDir.Text.Trim()
    $script:State.firmwareDir = $ui.TbFw.Text.Trim()
    Save-State
    Start-Steps
})

# ====================================================================== captures ===
# -Screenshot : rend chaque page avec des données de démonstration (rien n'est exécuté).
function Save-Png([string]$path) {
    $win.UpdateLayout()
    $scale = 1.5
    $w = [int]($win.ActualWidth * $scale); $h = [int]($win.ActualHeight * $scale)
    $dpi = [double](96 * $scale)
    $rtb = [Windows.Media.Imaging.RenderTargetBitmap]::new($w, $h, $dpi, $dpi, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($win.Content)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); try { $enc.Save($fs) } finally { $fs.Close() }
}
function Invoke-Screenshots([string]$dir) {
    [void](New-Item -ItemType Directory -Force -Path $dir)
    # Inventaire de démonstration (pas les chemins de ce PC).
    $script:State.installDir = 'G:\vphone'; $ui.TbDir.Text = 'G:\vphone'; $ui.TbFw.Text = ''
    $script:Plan = [pscustomobject]@{
        vphoneWindows = $null; phoneFolder = $null; ubuntu = $null
        ipsw = "D:\Downloads\$IpswName"; cloudos = 'D:\Downloads\cloudOS-23E5207q.ipsw'
        work = [pscustomobject]@{ distro = 'Ubuntu-26.04'; user = 'alex'; score = 2; tools = $true; vm = $null; vmSteps = 0
                                  vmDone = $false; sudo = $true; busy = $false; ours = $false }
    }
    Show-Page 'PageWelcome'; Show-Checks
    Save-Png (Join-Path $dir 'welcome.png')
    Show-Page 'PageProgress'; Set-Live 'run'
    $ui.StepText.Text = "Restauration d'iOS dans le disque virtuel (30 à 60 min)"
    $ui.ElapsedText.Text = '2 h 47 min depuis l''ouverture de l''assistant'
    Set-Phase 'install'
    $win.UpdateLayout(); Set-Progress 61
    $ui.LogBox.Text = @(
        '==> [15:21:04] Building the iPhone (several hours, mostly waiting)',
        '==>   • sanity  (already done)', '==>   • firmware  (already done)', '==>   • gpu-driver  (already done)',
        '==> ▶ prepare', '==> ▶ patch', '==> ▶ restore', '+ vphone-cli restore -l devices ios27 --ecid 0x2316… -v',
        'Sending FirmwareUpdaterPreflight response', 'Updating Savage (60)', 'Requesting EAN Data (74)',
        'Restoring image (13)', 'Done sending filesystem', 'Verifying restore (14)') -join "`n"
    $ui.ShimmerX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null); $ui.ShimmerX.X = 260
    $ui.SpinRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
    Save-Png (Join-Path $dir 'progress.png')
    $script:State.installDir = 'G:\vphone'
    Show-Done
    Save-Png (Join-Path $dir 'done.png')
    [void](Show-AskPreview (Join-Path $dir 'alert.png'))
}
function Show-AskPreview([string]$path) {
    # Capture de l'alerte « Installer WSL2 » sans l'afficher.
    $x = Add-Theme (@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="340" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True" Background="#1E1E20" ShowInTaskbar="False"
        FontFamily="SF Pro Text, Segoe UI Variable Text, Segoe UI" Foreground="#F5F5F7" Left="-4000" Top="-4000">
  <Border Margin="20" CornerRadius="12" Background="#2C2C2E" BorderBrush="#26FFFFFF" BorderThickness="1" Padding="18,20,18,16">
    <StackPanel>
      <Image x:Name="Ico" Width="40" Height="40" HorizontalAlignment="Center"/>
      <TextBlock FontSize="13" FontWeight="Bold" TextAlignment="Center" Margin="0,12,0,0" Text="Installer WSL2"/>
      <TextBlock FontSize="11.5" Foreground="#C7C7CC" TextAlignment="Center" TextWrapping="Wrap" Margin="0,6,0,0" Text="Windows va demander les droits administrateur, puis il faudra redémarrer le PC. L'assistant se rouvrira tout seul après le redémarrage."/>
      <Grid Margin="0,18,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/></Grid.ColumnDefinitions>
        <Button Style="{StaticResource Push}" Content="Annuler" MinWidth="0"/>
        <Button Grid.Column="2" Style="{StaticResource Primary}" Content="Installer WSL2" MinWidth="0"/>
      </Grid>
    </StackPanel>
  </Border>
</Window>
"@)
    $d = ConvertFrom-Xaml $x
    $d.FindName('Ico').Source = $Logo
    $d.Show(); $d.UpdateLayout()
    $scale = 1.5; $dpi = [double](96 * $scale)
    $rtb = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]($d.ActualWidth * $scale), [int]($d.ActualHeight * $scale), $dpi, $dpi, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($d.Content)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); try { $enc.Save($fs) } finally { $fs.Close() }
    $d.Close()
}

# ======================================================================= démarrage ===
$d0 = $script:State.installDir
# Versions <= 0.2.1 ajoutaient \vphone même à un dossier déjà nommé vphone.
if ($d0 -match '\\vphone\\vphone$' -and -not (Test-Path -LiteralPath (Join-Path $d0 'vm'))) { $d0 = Split-Path -Parent $d0 }
$ui.TbDir.Text = if ($d0) { $d0 } else { Get-BestInstallDir }
$ui.TbFw.Text = $script:State.firmwareDir
$win.Add_ContentRendered({
    if ($Screenshot) {
        try { Invoke-Screenshots $Screenshot } catch { [Console]::Error.WriteLine("$($_.Exception.Message)`n$($_.ScriptStackTrace)") } finally { $win.Close() }
        return
    }
    if ($script:State.phase -eq 'running' -or $Resume) { Start-Steps }
    elseif ($script:State.phase -eq 'done') { Show-Done }
    else { Show-Page 'PageWelcome'; Update-Checks }
})
Show-Page 'PageWelcome'
[void]$win.ShowDialog()
