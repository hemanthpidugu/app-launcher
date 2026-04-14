<# ============================================================
   APP LAUNCHER - Daily Startup Automation (GUI)
   ============================================================
   1. Save both files (.ps1 and .bat) in the same folder
   2. Double-click "Run-AppLauncher.bat"
   ============================================================ #>

trap {
    Write-Host "`n  ERROR: $_" -ForegroundColor Red
    Read-Host "`n  Press Enter to exit"
    exit 1
}

$ErrorActionPreference = "Stop"

$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }
$configPath = Join-Path $scriptDir "launch-config.json"

Write-Host "`n  App Launcher starting..." -ForegroundColor Cyan

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# ══════════════════════════════════════════════
#  Discover installed apps
# ══════════════════════════════════════════════
function Find-InstalledApps {
    Write-Host "  Scanning for installed apps..." -ForegroundColor Cyan
    $apps = @{}

    # Start Menu shortcuts
    Write-Host "    Start Menu..." -ForegroundColor DarkGray
    try {
        $shell = New-Object -ComObject WScript.Shell
        $paths = @(
            "$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
            "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
        )
        foreach ($menuPath in $paths) {
            if (Test-Path $menuPath) {
                Get-ChildItem -Path $menuPath -Filter "*.lnk" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        $sc = $shell.CreateShortcut($_.FullName)
                        $tp = $sc.TargetPath
                        if (-not $tp) { return }
                        if (-not (Test-Path $tp -ErrorAction SilentlyContinue)) { return }
                        if ((Get-Item $tp -ErrorAction SilentlyContinue).PSIsContainer) { return }
                        $bn = [IO.Path]::GetFileNameWithoutExtension($tp).ToLower()
                        foreach ($p in @("unins","uninst","setup","update","helper","crash","repair","migrate")) {
                            if ($bn -like "*$p*") { return }
                        }
                        $dn = [IO.Path]::GetFileNameWithoutExtension($_.Name)
                        $k = $dn.ToLower()
                        if (-not $apps.ContainsKey($k)) { $apps[$k] = @{ Name=$dn; Path=$tp } }
                    } catch {}
                }
            }
        }
    } catch {}

    # Registry
    Write-Host "    Registry..." -ForegroundColor DarkGray
    foreach ($rp in @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )) {
        try {
            Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue | ForEach-Object {
                $n = $_.DisplayName; $ic = $_.DisplayIcon; $il = $_.InstallLocation
                if (-not $n) { return }
                $ep = $null
                if ($ic -and $ic -match '^([^,]+\.exe)') {
                    $c = $Matches[1].Trim('"')
                    if (Test-Path $c -ErrorAction SilentlyContinue) { $ep = $c }
                }
                if (-not $ep -and $il -and (Test-Path $il -ErrorAction SilentlyContinue)) {
                    $me = Get-ChildItem $il -Filter "*.exe" -Depth 1 -ErrorAction SilentlyContinue |
                        Where-Object { $_.BaseName -notmatch "(unins|setup|update|helper|crash|repair)" } |
                        Sort-Object Length -Descending | Select-Object -First 1
                    if ($me) { $ep = $me.FullName }
                }
                if ($ep) {
                    $k = $n.ToLower()
                    if (-not $apps.ContainsKey($k)) { $apps[$k] = @{ Name=$n; Path=$ep } }
                }
            }
        } catch {}
    }

    # PATH commands
    Write-Host "    PATH commands..." -ForegroundColor DarkGray
    foreach ($item in @(
        @{N="Visual Studio Code";C="code"},@{N="Google Chrome";C="chrome"},
        @{N="Microsoft Edge";C="msedge"},@{N="Firefox";C="firefox"},
        @{N="Git Bash";C="git"},@{N="Node.js";C="node"},@{N="Python";C="python"},
        @{N="Windows Terminal";C="wt"},@{N="Notepad++";C="notepad++"},@{N="PowerShell 7";C="pwsh"}
    )) {
        $k = $item.N.ToLower()
        if (-not $apps.ContainsKey($k)) {
            $f = Get-Command $item.C -ErrorAction SilentlyContinue
            if ($f) { $apps[$k] = @{ Name=$item.N; Path=if($f.Source){$f.Source}else{$item.C} } }
        }
    }

    # Known apps with reliable launch URIs/commands
    # These override any auto-detected paths for accuracy
    Write-Host "    Known app overrides..." -ForegroundColor DarkGray
    $knownApps = @(
        @{ Name="Microsoft Teams";    PkgMatch="MSTeams";          Launch="msteams:" },
        @{ Name="Microsoft Outlook";  PkgMatch="OutlookForWindows"; Launch="ms-outlook:" },
        @{ Name="WhatsApp";           PkgMatch="WhatsApp";         Launch="whatsapp:" },
        @{ Name="Spotify";            PkgMatch="SpotifyAB";        Launch="spotify:" },
        @{ Name="Xbox";               PkgMatch="GamingApp";        Launch="xbox:" },
        @{ Name="Microsoft To Do";    PkgMatch="Todos";            Launch="ms-todo:" },
        @{ Name="Calculator";         PkgMatch="Calculator";       Launch="calculator:" },
        @{ Name="Windows Clock";      PkgMatch="WindowsAlarms";    Launch="ms-clock:" }
    )
    foreach ($ka in $knownApps) {
        $pkg = Get-AppxPackage -Name "*$($ka.PkgMatch)*" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pkg) {
            $k = $ka.Name.ToLower()
            if (-not $apps.ContainsKey($k)) {
                $apps[$k] = @{ Name=$ka.Name; Path=$ka.Launch }
            }
        }
    }

    # Store / UWP apps (auto-detect remaining)
    Write-Host "    Store apps..." -ForegroundColor DarkGray
    # App IDs to skip - internal modules, background tasks, etc.
    $skipAppIds = @("Remote","Module","Container","Helper","Background","Agent","Service","Extension")
    try {
        Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $mp = Join-Path $_.InstallLocation "AppxManifest.xml"
                if (-not (Test-Path $mp)) { return }
                $xd = New-Object System.Xml.XmlDocument
                $xd.Load($mp)
                $dn = $xd.Package.Properties.DisplayName
                $an = $xd.Package.Applications
                if ($_.IsFramework -or -not $an -or -not $an.Application) { return }
                if ($dn -match "^ms-resource:" -or $dn -match "\.") { return }

                # Get all Application entries, filter out internal ones
                $appNodes = @()
                if ($an.Application -is [System.Xml.XmlElement]) {
                    $appNodes = @($an.Application)
                } elseif ($an.Application.Count -gt 0) {
                    $appNodes = @($an.Application)
                }

                $ai = $null
                foreach ($node in $appNodes) {
                    $id = $node.GetAttribute("Id")
                    $isInternal = $false
                    foreach ($skip in $skipAppIds) {
                        if ($id -like "*$skip*") { $isInternal = $true; break }
                    }
                    if (-not $isInternal) { $ai = $id; break }
                }
                # Fallback to first entry if all were filtered
                if (-not $ai -and $appNodes.Count -gt 0) {
                    $ai = $appNodes[0].GetAttribute("Id")
                }

                if (-not $ai) { return }
                $k = $dn.ToLower()
                if (-not $apps.ContainsKey($k)) {
                    $apps[$k] = @{ Name=$dn; Path="shell:AppsFolder\$($_.PackageFamilyName)!$ai" }
                }
            } catch {}
        }
    } catch {}

    Write-Host "  Found $($apps.Count) apps total.`n" -ForegroundColor Green
    return $apps.Values | Sort-Object { $_.Name }
}

# ══════════════════════════════════════════════
#  GUI: App Selector Window
# ══════════════════════════════════════════════
function Show-AppSelector {
    param([array]$AllApps, [array]$PreSelected)

    $xamlString = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="App Launcher - Select Your Daily Apps"
        Width="680" Height="600"
        WindowStartupLocation="CenterScreen"
        Background="#1a1a2e" Foreground="White"
        ResizeMode="CanResizeWithGrip">
    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" Margin="0,0,0,14">
            <TextBlock Text="Select Your Daily Apps" FontSize="20" FontWeight="Bold" Foreground="#e0e0f0"/>
            <TextBlock Text="These will launch each time you run the script" FontSize="13" Foreground="#8888a8" Margin="0,4,0,0"/>
        </StackPanel>

        <Border Grid.Row="1" Background="#22223a" CornerRadius="8" Padding="12,10" Margin="0,0,0,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock Grid.Column="0" Text="Search:" FontSize="14" Foreground="#8888a8" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <TextBox Name="SearchBox" Grid.Column="1" Background="Transparent" BorderThickness="0"
                         Foreground="White" FontSize="14" VerticalAlignment="Center" CaretBrush="White"/>
                <TextBlock Name="CountLabel" Grid.Column="2" FontSize="12" Foreground="#6366f1"
                           VerticalAlignment="Center" Margin="10,0,0,0"/>
            </Grid>
        </Border>

        <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,0,0,8">
            <Button Name="SelectAllBtn" Content="Select All Visible" Padding="12,6" Margin="0,0,8,0" Cursor="Hand" FontSize="12"
                    Background="#2a2a3e" Foreground="#a0a0b8" BorderBrush="#3a3a50" BorderThickness="1"/>
            <Button Name="ClearAllBtn" Content="Clear All" Padding="12,6" Cursor="Hand" FontSize="12"
                    Background="#2a2a3e" Foreground="#a0a0b8" BorderBrush="#3a3a50" BorderThickness="1"/>
        </StackPanel>

        <Border Grid.Row="3" Background="#22223a" CornerRadius="8" Padding="8,4">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel Name="AppList"/>
            </ScrollViewer>
        </Border>

        <Border Grid.Row="4" Margin="0,10,0,0" Background="#1e1e36" CornerRadius="8" Padding="14,10">
            <StackPanel>
                <TextBlock Name="SelectedLabel" Text="0 apps selected" FontSize="13" Foreground="#8888a8"/>
                <TextBlock Name="SelectedNames" Text="" FontSize="12" Foreground="#6366f1"
                           TextWrapping="Wrap" Margin="0,4,0,0"/>
            </StackPanel>
        </Border>

        <Grid Grid.Row="5" Margin="0,12,0,0">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>

            <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock Text="Delay:" Foreground="#8888a8" FontSize="13" VerticalAlignment="Center" Margin="0,0,8,0"/>
                <ComboBox Name="DelayCombo" Width="58" SelectedIndex="1" FontSize="13">
                    <ComboBoxItem Content="1s"/>
                    <ComboBoxItem Content="2s"/>
                    <ComboBoxItem Content="3s"/>
                    <ComboBoxItem Content="5s"/>
                </ComboBox>
            </StackPanel>

            <Button Name="CancelBtn" Grid.Column="2" Content="Cancel" Padding="18,10" Margin="0,0,10,0" Cursor="Hand" FontSize="13"
                    Background="#2a2a3e" Foreground="#a0a0b8" BorderBrush="#3a3a50" BorderThickness="1"/>

            <Button Name="SaveBtn" Grid.Column="3" Content="Save and Launch" Padding="22,10" Cursor="Hand"
                    FontSize="14" FontWeight="SemiBold" Background="#6366f1" Foreground="White" BorderThickness="0"/>
        </Grid>
    </Grid>
</Window>
'@

    $window = [Windows.Markup.XamlReader]::Parse($xamlString)

    $searchBox     = $window.FindName("SearchBox")
    $countLabel    = $window.FindName("CountLabel")
    $appList       = $window.FindName("AppList")
    $selectedLabel = $window.FindName("SelectedLabel")
    $selectedNames = $window.FindName("SelectedNames")
    $selectAllBtn  = $window.FindName("SelectAllBtn")
    $clearAllBtn   = $window.FindName("ClearAllBtn")
    $saveBtn       = $window.FindName("SaveBtn")
    $cancelBtn     = $window.FindName("CancelBtn")
    $delayCombo    = $window.FindName("DelayCombo")

    $script:checkBoxes = [System.Collections.ArrayList]::new()
    $script:selectorResult = $null

    foreach ($app in $AllApps) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content   = "  $($app.Name)"
        $cb.Tag       = $app
        $cb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#d0d0e0")
        $cb.FontSize  = 13
        $cb.Cursor    = [System.Windows.Input.Cursors]::Hand
        $cb.Margin    = [System.Windows.Thickness]::new(2,2,2,2)
        $cb.Padding   = [System.Windows.Thickness]::new(6,6,6,6)

        if ($PreSelected -and ($PreSelected | Where-Object { $_.name -eq $app.Name })) {
            $cb.IsChecked = $true
        }

        $cb.Add_Checked({ Update-SelectionSummary })
        $cb.Add_Unchecked({ Update-SelectionSummary })

        $appList.Children.Add($cb) | Out-Null
        $script:checkBoxes.Add($cb) | Out-Null
    }

    $countLabel.Text = "$($AllApps.Count) apps found"

    function Update-SelectionSummary {
        $checked = @($script:checkBoxes | Where-Object { $_.IsChecked -eq $true })
        $selectedLabel.Text = "$($checked.Count) app$(if($checked.Count -ne 1){'s'}) selected"
        $names = ($checked | ForEach-Object { $_.Tag.Name }) -join ",  "
        $selectedNames.Text = if ($names) { $names } else { "" }
    }

    $searchBox.Add_TextChanged({
        $term = $searchBox.Text.ToLower()
        $visible = 0
        foreach ($cb in $script:checkBoxes) {
            if (-not $term -or $cb.Tag.Name.ToLower().Contains($term)) {
                $cb.Visibility = "Visible"; $visible++
            } else {
                $cb.Visibility = "Collapsed"
            }
        }
        $countLabel.Text = "$visible of $($AllApps.Count) shown"
    })

    $selectAllBtn.Add_Click({
        foreach ($cb in $script:checkBoxes) { if ($cb.Visibility -eq "Visible") { $cb.IsChecked = $true } }
        Update-SelectionSummary
    })

    $clearAllBtn.Add_Click({
        foreach ($cb in $script:checkBoxes) { $cb.IsChecked = $false }
        Update-SelectionSummary
    })

    $cancelBtn.Add_Click({ $script:selectorResult = $null; $window.Close() })

    $saveBtn.Add_Click({
        $checked = @($script:checkBoxes | Where-Object { $_.IsChecked -eq $true })
        if ($checked.Count -eq 0) {
            [System.Windows.MessageBox]::Show("Please select at least one app.", "No Apps Selected", "OK", "Warning")
            return
        }
        $delayVal = [int]($delayCombo.SelectedItem.Content.ToString().TrimEnd('s'))
        $script:selectorResult = @{
            Delay = $delayVal
            Apps  = @($checked | ForEach-Object { @{ Name = $_.Tag.Name; Path = $_.Tag.Path } })
        }
        $window.Close()
    })

    Update-SelectionSummary
    $window.ShowDialog() | Out-Null
    return $script:selectorResult
}

# ══════════════════════════════════════════════
#  GUI: Launch Confirmation Window
# ══════════════════════════════════════════════
function Show-LaunchWindow {
    param($Config)

    # Build window programmatically to avoid all XAML parsing issues
    $window = New-Object System.Windows.Window
    $window.Title = "App Launcher"
    $window.Width = 440
    $window.Height = 420
    $window.WindowStartupLocation = "CenterScreen"
    $window.Background = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#1a1a2e")
    $window.ResizeMode = "NoResize"

    $mainGrid = New-Object System.Windows.Controls.Grid
    $mainGrid.Margin = [System.Windows.Thickness]::new(24)

    # Row definitions
    foreach ($h in @("Auto","*","Auto","Auto")) {
        $rd = New-Object System.Windows.Controls.RowDefinition
        $rd.Height = if ($h -eq "*") { [System.Windows.GridLength]::new(1, "Star") } else { [System.Windows.GridLength]::Auto }
        $mainGrid.RowDefinitions.Add($rd)
    }

    # Header
    $header = New-Object System.Windows.Controls.StackPanel
    $header.Margin = [System.Windows.Thickness]::new(0,0,0,14)
    [System.Windows.Controls.Grid]::SetRow($header, 0)

    $title = New-Object System.Windows.Controls.TextBlock
    $title.Text = "Ready to Launch"
    $title.FontSize = 20
    $title.FontWeight = "Bold"
    $title.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#e0e0f0")
    $header.Children.Add($title) | Out-Null

    $subtitle = New-Object System.Windows.Controls.TextBlock
    $subtitle.Text = "The following apps will be opened:"
    $subtitle.FontSize = 13
    $subtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#8888a8")
    $subtitle.Margin = [System.Windows.Thickness]::new(0,6,0,0)
    $header.Children.Add($subtitle) | Out-Null

    $mainGrid.Children.Add($header) | Out-Null

    # App list in a border
    $border = New-Object System.Windows.Controls.Border
    $border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#22223a")
    $border.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $border.Padding = [System.Windows.Thickness]::new(16,12,16,12)
    [System.Windows.Controls.Grid]::SetRow($border, 1)

    $scroll = New-Object System.Windows.Controls.ScrollViewer
    $scroll.VerticalScrollBarVisibility = "Auto"
    $listPanel = New-Object System.Windows.Controls.StackPanel

    $i = 1
    foreach ($app in $Config.apps) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = "  $i.  $($app.name)"
        $tb.FontSize = 14
        $tb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#a0f0a0")
        $tb.Margin = [System.Windows.Thickness]::new(0,4,0,4)
        $listPanel.Children.Add($tb) | Out-Null
        $i++
    }

    $scroll.Content = $listPanel
    $border.Child = $scroll
    $mainGrid.Children.Add($border) | Out-Null

    # Delay info
    $delayText = New-Object System.Windows.Controls.TextBlock
    $delayText.Text = "Delay between apps: $($Config.delayBetweenApps)s"
    $delayText.FontSize = 12
    $delayText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#555570")
    $delayText.Margin = [System.Windows.Thickness]::new(0,10,0,14)
    [System.Windows.Controls.Grid]::SetRow($delayText, 2)
    $mainGrid.Children.Add($delayText) | Out-Null

    # Button row
    $btnGrid = New-Object System.Windows.Controls.Grid
    [System.Windows.Controls.Grid]::SetRow($btnGrid, 3)
    foreach ($w in @("Auto","*","Auto","Auto")) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = if ($w -eq "*") { [System.Windows.GridLength]::new(1, "Star") } else { [System.Windows.GridLength]::Auto }
        $btnGrid.ColumnDefinitions.Add($cd)
    }

    $brushBg   = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#2a2a3e")
    $brushFg   = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#a0a0b8")
    $brushBdr  = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#3a3a50")
    $brushAcct = [System.Windows.Media.BrushConverter]::new().ConvertFrom("#6366f1")
    $brushWhte = [System.Windows.Media.Brushes]::White

    $script:launchAction = "cancel"

    # Reconfigure button
    $reconfigBtn = New-Object System.Windows.Controls.Button
    $reconfigBtn.Content = "Reconfigure"
    $reconfigBtn.Padding = [System.Windows.Thickness]::new(14,10,14,10)
    $reconfigBtn.FontSize = 12
    $reconfigBtn.Background = $brushBg
    $reconfigBtn.Foreground = $brushFg
    $reconfigBtn.BorderBrush = $brushBdr
    $reconfigBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    [System.Windows.Controls.Grid]::SetColumn($reconfigBtn, 0)
    $reconfigBtn.Add_Click({ $script:launchAction = "reconfigure"; $window.Close() })
    $btnGrid.Children.Add($reconfigBtn) | Out-Null

    # Cancel button
    $cancelBtn = New-Object System.Windows.Controls.Button
    $cancelBtn.Content = "Cancel"
    $cancelBtn.Padding = [System.Windows.Thickness]::new(18,10,18,10)
    $cancelBtn.Margin = [System.Windows.Thickness]::new(0,0,10,0)
    $cancelBtn.FontSize = 13
    $cancelBtn.Background = $brushBg
    $cancelBtn.Foreground = $brushFg
    $cancelBtn.BorderBrush = $brushBdr
    $cancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    [System.Windows.Controls.Grid]::SetColumn($cancelBtn, 2)
    $cancelBtn.Add_Click({ $script:launchAction = "cancel"; $window.Close() })
    $btnGrid.Children.Add($cancelBtn) | Out-Null

    # Launch button
    $launchBtn = New-Object System.Windows.Controls.Button
    $launchBtn.Content = "Launch All"
    $launchBtn.Padding = [System.Windows.Thickness]::new(22,10,22,10)
    $launchBtn.FontSize = 14
    $launchBtn.FontWeight = "SemiBold"
    $launchBtn.Background = $brushAcct
    $launchBtn.Foreground = $brushWhte
    $launchBtn.BorderThickness = [System.Windows.Thickness]::new(0)
    $launchBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    [System.Windows.Controls.Grid]::SetColumn($launchBtn, 3)
    $launchBtn.Add_Click({ $script:launchAction = "launch"; $window.Close() })
    $btnGrid.Children.Add($launchBtn) | Out-Null

    $mainGrid.Children.Add($btnGrid) | Out-Null
    $window.Content = $mainGrid
    $window.ShowDialog() | Out-Null

    return $script:launchAction
}

# ══════════════════════════════════════════════
#  Launch all apps
# ══════════════════════════════════════════════
function Start-AllApps {
    param($Config)
    $delay  = $Config.delayBetweenApps
    $failed = @()

    foreach ($app in $Config.apps) {
        try {
            Write-Host "    Launching $($app.name)..." -ForegroundColor DarkGray
            if ($app.path -like "shell:*") {
                Start-Process "explorer.exe" -ArgumentList $app.path
            } elseif ($app.path -match '^[a-zA-Z\-]+:$') {
                # Protocol URI like msteams:, ms-outlook:, spotify:
                Start-Process $app.path
            } else {
                Start-Process $app.path
            }
        } catch {
            $failed += $app.name
            Write-Host "    FAILED: $($app.name)" -ForegroundColor Red
        }
        Start-Sleep -Seconds $delay
    }

    if ($failed.Count -gt 0) {
        [System.Windows.MessageBox]::Show(
            "Launched $($Config.apps.Count - $failed.Count) of $($Config.apps.Count) apps.`n`nFailed: $($failed -join ', ')",
            "App Launcher", "OK", "Warning")
    } else {
        [System.Windows.MessageBox]::Show("All $($Config.apps.Count) apps launched!", "App Launcher", "OK", "Information")
    }
}

# ══════════════════════════════════════════════
#  Save config
# ══════════════════════════════════════════════
function Save-Config {
    param([array]$Apps, [int]$Delay)
    @{
        delayBetweenApps = $Delay
        apps = @($Apps | ForEach-Object { @{ name = $_.Name; path = $_.Path } })
    } | ConvertTo-Json -Depth 3 | Set-Content $configPath -Encoding UTF8
}

# ══════════════════════════════════════════════
#  MAIN
# ══════════════════════════════════════════════
$needsConfig = $true

if (Test-Path $configPath) {
    try {
        $config = Get-Content $configPath -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($config.apps.Count -gt 0) { $needsConfig = $false }
    } catch { Write-Host "  Config corrupted, will reconfigure." -ForegroundColor Yellow }
}

if ($needsConfig) {
    $allApps = Find-InstalledApps
    if ($allApps.Count -eq 0) {
        [System.Windows.MessageBox]::Show("No apps detected. Try running as Administrator.", "App Launcher", "OK", "Warning")
        exit
    }
    $result = Show-AppSelector -AllApps $allApps -PreSelected @()
    if (-not $result) { Write-Host "  Cancelled." -ForegroundColor Yellow; exit }
    Save-Config -Apps $result.Apps -Delay $result.Delay
    $config = Get-Content $configPath -Raw | ConvertFrom-Json
    Write-Host "  Config saved." -ForegroundColor Green
}

while ($true) {
    $action = Show-LaunchWindow -Config $config
    switch ($action) {
        "launch" {
            Write-Host "  Launching..." -ForegroundColor Cyan
            Start-AllApps -Config $config
            break
        }
        "reconfigure" {
            Write-Host "  Re-scanning..." -ForegroundColor Cyan
            $allApps = Find-InstalledApps
            $result = Show-AppSelector -AllApps $allApps -PreSelected $config.apps
            if ($result) {
                Save-Config -Apps $result.Apps -Delay $result.Delay
                $config = Get-Content $configPath -Raw | ConvertFrom-Json
            }
            continue
        }
        default { break }
    }
    break
}
