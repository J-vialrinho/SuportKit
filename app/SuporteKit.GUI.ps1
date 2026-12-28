<#
.SYNOPSIS
    SuporteKit.GUI.ps1 - Interface gráfica WPF opcional para o SuporteKit.

.DESCRIPTION
    Reaproveita os módulos HardwareModule.ps1, NetworkModule.ps1 e ReportModule.ps1 sem alterar
    o fluxo de terminal/CLI do SuporteKit.ps1. Requer PowerShell com -STA (já configurado no SuporteKit.GUI.bat).
#>

[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$LogPath = "",
    [string]$ReportPath = ""
)

# Garante STA para WPF
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    Write-Host '[AVISO] Reiniciando em modo STA para abrir a interface gráfica...' -ForegroundColor Yellow
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"")
    if ($DryRun) { $argsList += '-DryRun' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList
    exit 0
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# ==============================================================================
# Configurações e helpers compatíveis com os módulos do SuporteKit
# ==============================================================================
$Script:Version    = '1.2.0'
$Script:BaseDir    = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$Script:RootDir    = if ((Split-Path -Leaf $Script:BaseDir) -eq 'app') { Split-Path -Parent $Script:BaseDir } else { $Script:BaseDir }
$Script:LogDir     = if ([string]::IsNullOrWhiteSpace($LogPath))    { Join-Path $Script:RootDir 'logs' }    else { $LogPath }
$Script:ReportDir  = if ([string]::IsNullOrWhiteSpace($ReportPath)) { Join-Path $Script:RootDir 'reports' } else { $ReportPath }
$Script:HostName   = $env:COMPUTERNAME
$Script:UserName   = if ($env:USERDOMAIN) { "$($env:USERDOMAIN)\$($env:USERNAME)" } else { $env:USERNAME }
$Script:SessionId  = (Get-Date -Format 'yyyyMMdd_HHmmss')
$Script:LogFile    = Join-Path $Script:LogDir "SuporteKit_GUI_$($Script:SessionId).log"
$Script:DryRunFlag = [bool]$DryRun
$Script:Mode       = if ($Script:DryRunFlag) { 'DryRun' } else { 'Normal' }

function Initialize-Directory {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Write-AuditLog {
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][string]$Result,
        [string]$Details = ''
    )
    try {
        Initialize-Directory -Path $Script:LogDir
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $modeNow = if ($Script:DryRunFlag) { 'DryRun' } else { 'Normal' }
        $safe = if ($Details) { " | Detalhes: $($Details -replace '\r?\n', ' ')" } else { '' }
        Add-Content -LiteralPath $Script:LogFile -Value "[$ts] Host=$($Script:HostName) | Usuario=$($Script:UserName) | Modo=$modeNow | Opcao=$Action | Resultado=$Result$safe" -Encoding UTF8
    } catch {}
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-SystemSummary {
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'"
    $uptime = (Get-Date) - $os.LastBootUpTime
    $dv = ''
    try {
        $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        if ($cv.PSObject.Properties['DisplayVersion']) { $dv = $cv.DisplayVersion }
        elseif ($cv.PSObject.Properties['ReleaseId']) { $dv = $cv.ReleaseId }
    } catch {}
    $freeGB  = if ($disk) { [math]::Round($disk.FreeSpace / 1GB, 2) } else { 0 }
    $totalGB = if ($disk) { [math]::Round($disk.Size / 1GB, 2) } else { 0 }
    $pctFree = if ($disk -and $disk.Size -gt 0) { [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1) } else { 0 }
    return [PSCustomObject]@{
        Hostname        = $Script:HostName
        Usuario         = $Script:UserName
        DataHora        = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Windows         = $os.Caption
        VersaoDisplay   = $dv
        Build           = $os.BuildNumber
        Arquitetura     = $os.OSArchitecture
        Fabricante      = $cs.Manufacturer
        Modelo          = $cs.Model
        SerialBIOS      = $bios.SerialNumber
        UltimoBoot      = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss')
        Uptime          = ('{0}d {1}h {2}m' -f $uptime.Days, $uptime.Hours, $uptime.Minutes)
        DiscoC_LivreGB  = $freeGB
        DiscoC_TotalGB  = $totalGB
        DiscoC_LivrePct = $pctFree
    }
}

function Get-NetworkSnapshot {
    $result = @()
    $configs = Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' -or $null -ne $_.IPv4Address }
    foreach ($cfg in $configs) {
        $ipv4 = if ($cfg.IPv4Address) {
            ($cfg.IPv4Address | Where-Object { $_ -and $_.PSObject.Properties['IPAddress'] } | ForEach-Object { $_.IPAddress }) -join ', '
        } else { '' }
        $gw = if ($cfg.IPv4DefaultGateway) {
            ($cfg.IPv4DefaultGateway | Where-Object { $_ -and $_.PSObject.Properties['NextHop'] } | ForEach-Object { $_.NextHop }) -join ', '
        } else { '' }
        $dns = if ($cfg.DNSServer) {
            ($cfg.DNSServer | Where-Object { $_ -and $_.PSObject.Properties['AddressFamily'] -and $_.AddressFamily -eq 2 -and $_.PSObject.Properties['ServerAddresses'] } | ForEach-Object { $_.ServerAddresses }) -join ', '
        } else { '' }
        $result += [PSCustomObject]@{
            Interface  = $cfg.InterfaceAlias
            Descricao  = $cfg.InterfaceDescription
            Status     = $cfg.NetAdapter.Status
            MAC        = $cfg.NetAdapter.MacAddress
            Velocidade = $cfg.NetAdapter.LinkSpeed
            IPv4       = if ($ipv4) { $ipv4 } else { 'N/A' }
            Gateway    = if ($gw)   { $gw }   else { 'N/A' }
            DNS        = if ($dns)  { $dns }  else { 'N/A' }
        }
    }
    return @($result)
}

# Carrega módulos compartilhados (com stubs silenciosos para funções de console)
function Write-Section { param([string]$Title) }
function Write-Info    { param([string]$Message) }
function Write-Ok      { param([string]$Message) }
function Write-WarnMsg { param([string]$Message) }
function Write-ErrMsg  { param([string]$Message) }
function Write-DryMsg  { param([string]$Message) }
function Confirm-Action { param([string]$Prompt, [switch]$RequireSim) return $true }
function Invoke-PlannedStep { param([string]$Description, [string]$CommandDisplay, [scriptblock]$ScriptBlock) }

$Script:HwLoaded  = $false
$Script:NetLoaded = $false
$Script:RepLoaded = $false
foreach ($mod in @(
    @{ Path = Join-Path $Script:BaseDir 'HardwareModule.ps1'; Flag = 'HwLoaded' },
    @{ Path = Join-Path $Script:BaseDir 'NetworkModule.ps1';  Flag = 'NetLoaded' },
    @{ Path = Join-Path $Script:BaseDir 'ReportModule.ps1';   Flag = 'RepLoaded' }
)) {
    if (Test-Path -LiteralPath $mod.Path) {
        try {
            . $mod.Path
            Set-Variable -Name $mod.Flag -Scope Script -Value $true
        } catch {}
    }
}

# ==============================================================================
# XAML da interface gráfica (tema escuro moderno)
# ==============================================================================
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="SuporteKit v$($Script:Version) - Central de Suporte Windows"
        Height="740" Width="1180" MinHeight="600" MinWidth="920"
        WindowStartupLocation="CenterScreen"
        Background="#0F172A" Foreground="#E2E8F0" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="SideBtn" TargetType="Button">
            <Setter Property="Background" Value="#1E293B"/>
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="BorderBrush" Value="#334155"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,8"/>
            <Setter Property="Margin" Value="0,0,0,6"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Background" Value="#334155"/>
                                <Setter Property="BorderBrush" Value="#38BDF8"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter Property="Background" Value="#0284C7"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="AccentBtn" TargetType="Button" BasedOn="{StaticResource SideBtn}">
            <Setter Property="Background" Value="#0284C7"/>
            <Setter Property="BorderBrush" Value="#38BDF8"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
        </Style>

        <Style x:Key="CardBorder" TargetType="Border">
            <Setter Property="Background" Value="#1E293B"/>
            <Setter Property="BorderBrush" Value="#334155"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="8"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="Margin" Value="0,0,10,0"/>
        </Style>

        <Style x:Key="SectionLbl" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#38BDF8"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Margin" Value="2,10,0,6"/>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Cabeçalho -->
        <Border Grid.Row="0" Background="#0B1220" BorderBrush="#1E293B" BorderThickness="0,0,0,1" Padding="18,12">
            <DockPanel LastChildFill="False">
                <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="SUPORTEKIT" FontSize="24" FontWeight="Bold" Foreground="#38BDF8" VerticalAlignment="Center"/>
                    <Border Background="#1E293B" CornerRadius="4" Padding="7,2" Margin="10,0,0,0" VerticalAlignment="Center">
                        <TextBlock Text="v$($Script:Version)" FontSize="11" Foreground="#94A3B8"/>
                    </Border>
                    <TextBlock Text="•  Bancada / N1 / N2" FontSize="12" Foreground="#64748B" Margin="10,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>

                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                    <CheckBox x:Name="ChkDryRun" Content="Modo Dry-Run (Simulação)" Foreground="#FBBF24"
                              VerticalAlignment="Center" Margin="0,0,16,0" FontSize="12" FontWeight="SemiBold"/>
                    <Border x:Name="BadgeAdmin" Background="#14532D" CornerRadius="12" Padding="10,4" VerticalAlignment="Center">
                        <TextBlock x:Name="TxtAdmin" Text="Administrador" FontSize="11" FontWeight="Bold" Foreground="#4ADE80"/>
                    </Border>
                </StackPanel>
            </DockPanel>
        </Border>

        <!-- Corpo principal -->
        <Grid Grid.Row="1" Margin="14">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="265"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Barra lateral de ações -->
            <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto" Margin="0,0,14,0">
                <StackPanel>
                    <TextBlock Text="DIAGNÓSTICO E COLETA" Style="{StaticResource SectionLbl}" Margin="2,0,0,6"/>
                    <Button x:Name="BtnDiag"      Style="{StaticResource SideBtn}" Content="⚡  Diagnóstico Rápido"/>
                    <Button x:Name="BtnHardware"  Style="{StaticResource SideBtn}" Content="💽  Saúde de Hardware (SMART)"/>
                    <Button x:Name="BtnDrivers"   Style="{StaticResource SideBtn}" Content="🔧  Drivers e Reboot Pendente"/>
                    <Button x:Name="BtnInventory" Style="{StaticResource SideBtn}" Content="📦  Inventário de Software"/>

                    <TextBlock Text="REDE AVANÇADA" Style="{StaticResource SectionLbl}"/>
                    <Button x:Name="BtnRoutes"    Style="{StaticResource SideBtn}" Content="🗺️  Rotas e Gateways"/>
                    <Button x:Name="BtnAdapters"  Style="{StaticResource SideBtn}" Content="🌐  Adaptadores e VPN"/>
                    <Button x:Name="BtnProxy"     Style="{StaticResource SideBtn}" Content="🛡️  Proxy (WinHTTP/WinINET)"/>
                    <Button x:Name="BtnConns"     Style="{StaticResource SideBtn}" Content="🔌  Conexões TCP + PID"/>
                    <Button x:Name="BtnFlushDns"  Style="{StaticResource SideBtn}" Content="🧹  Limpar Cache DNS + Teste"/>
                    <Button x:Name="BtnSpooler"   Style="{StaticResource SideBtn}" Content="🖨️  Reiniciar Spooler"/>

                    <TextBlock Text="RELATÓRIOS E MANUTENÇÃO" Style="{StaticResource SectionLbl}"/>
                    <Button x:Name="BtnTicket"    Style="{StaticResource AccentBtn}" Content="📄  Gerar Pacote Ticket + ZIP"/>
                    <Button x:Name="BtnRestore"   Style="{StaticResource SideBtn}" Content="⏪  Criar Ponto de Restauração"/>
                    <Button x:Name="BtnReports"   Style="{StaticResource SideBtn}" Content="📂  Abrir Pasta reports\"/>
                    <Button x:Name="BtnLogs"      Style="{StaticResource SideBtn}" Content="📝  Abrir Pasta logs\"/>
                </StackPanel>
            </ScrollViewer>

            <!-- Conteúdo à direita -->
            <Grid Grid.Column="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Cards de status -->
                <UniformGrid Grid.Row="0" Columns="4" Margin="0,0,0,12">
                    <Border Style="{StaticResource CardBorder}">
                        <StackPanel>
                            <TextBlock Text="HOSTNAME" FontSize="10" Foreground="#94A3B8" FontWeight="Bold"/>
                            <TextBlock x:Name="CardHost" Text="$($Script:HostName)" FontSize="15" FontWeight="SemiBold" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                    <Border Style="{StaticResource CardBorder}">
                        <StackPanel>
                            <TextBlock Text="USUÁRIO" FontSize="10" Foreground="#94A3B8" FontWeight="Bold"/>
                            <TextBlock x:Name="CardUser" Text="$($Script:UserName)" FontSize="12" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
                        </StackPanel>
                    </Border>
                    <Border Style="{StaticResource CardBorder}">
                        <StackPanel>
                            <TextBlock Text="DISCO C: LIVRE" FontSize="10" Foreground="#94A3B8" FontWeight="Bold"/>
                            <TextBlock x:Name="CardDisk" Text="..." FontSize="15" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                    <Border Style="{StaticResource CardBorder}" Margin="0">
                        <StackPanel>
                            <TextBlock Text="MODO ATUAL" FontSize="10" Foreground="#94A3B8" FontWeight="Bold"/>
                            <TextBlock x:Name="CardMode" Text="NORMAL" FontSize="15" FontWeight="SemiBold" Foreground="#4ADE80" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                </UniformGrid>

                <!-- Abas -->
                <TabControl Grid.Row="1" Background="#1E293B" BorderBrush="#334155">
                    <TabItem Header="  Saída / Console  ">
                        <Grid Margin="10">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                <TextBlock DockPanel.Dock="Left" Text="Resultado das execuções (texto monoespaçado)" Foreground="#94A3B8" FontSize="12" VerticalAlignment="Center"/>
                                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                                    <Button x:Name="BtnCopy"  Content="Copiar" Style="{StaticResource SideBtn}" Padding="10,4" Margin="0,0,6,0" FontSize="12"/>
                                    <Button x:Name="BtnClear" Content="Limpar" Style="{StaticResource SideBtn}" Padding="10,4" Margin="0" FontSize="12"/>
                                </StackPanel>
                            </DockPanel>
                            <TextBox x:Name="TxtOutput" Grid.Row="1"
                                     Background="#0B1220" Foreground="#E2E8F0" BorderBrush="#334155"
                                     FontFamily="Consolas" FontSize="12.5" Padding="10"
                                     IsReadOnly="True" TextWrapping="NoWrap"
                                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
                        </Grid>
                    </TabItem>

                    <TabItem Header="  Ferramentas Rápidas  ">
                        <ScrollViewer VerticalScrollBarVisibility="Auto" Margin="14">
                            <StackPanel>
                                <!-- Teste TCP -->
                                <Border Background="#0F172A" BorderBrush="#334155" BorderThickness="1" CornerRadius="8" Padding="14" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="Teste de Portas TCP com Latência" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="220"/>
                                                <ColumnDefinition Width="120"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBox x:Name="InpTcpHost" Grid.Column="0" Text="1.1.1.1" Background="#1E293B" Foreground="White" BorderBrush="#334155" Padding="8,6" Margin="0,0,8,0"/>
                                            <TextBox x:Name="InpTcpPorts" Grid.Column="1" Text="443,3389,445,53,80" Background="#1E293B" Foreground="White" BorderBrush="#334155" Padding="8,6" Margin="0,0,8,0"/>
                                            <Button x:Name="BtnRunTcp" Grid.Column="2" Content="Testar TCP" Style="{StaticResource AccentBtn}" Margin="0" Padding="8,6"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <!-- Comparar DNS -->
                                <Border Background="#0F172A" BorderBrush="#334155" BorderThickness="1" CornerRadius="8" Padding="14" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="Comparar DNS Local vs Externo (1.1.1.1 / 8.8.8.8)" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="140"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBox x:Name="InpDnsDomain" Grid.Column="0" Text="google.com" Background="#1E293B" Foreground="White" BorderBrush="#334155" Padding="8,6" Margin="0,0,8,0"/>
                                            <Button x:Name="BtnRunDnsCmp" Grid.Column="1" Content="Comparar DNS" Style="{StaticResource AccentBtn}" Margin="0" Padding="8,6"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <!-- Inspeção TLS -->
                                <Border Background="#0F172A" BorderBrush="#334155" BorderThickness="1" CornerRadius="8" Padding="14" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="Inspecionar Certificado TLS (cadeia, SAN e expiração)" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="140"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBox x:Name="InpTlsHost" Grid.Column="0" Text="google.com:443" Background="#1E293B" Foreground="White" BorderBrush="#334155" Padding="8,6" Margin="0,0,8,0"/>
                                            <Button x:Name="BtnRunTls" Grid.Column="1" Content="Inspecionar TLS" Style="{StaticResource AccentBtn}" Margin="0" Padding="8,6"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <!-- Atalhos Nativos -->
                                <Border Background="#0F172A" BorderBrush="#334155" BorderThickness="1" CornerRadius="8" Padding="14">
                                    <StackPanel>
                                        <TextBlock Text="Atalhos Nativos do Windows" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                                        <WrapPanel>
                                            <Button x:Name="BtnScNcpa"     Content="ncpa.cpl (Rede)"          Style="{StaticResource SideBtn}" Margin="0,0,8,6"/>
                                            <Button x:Name="BtnScMsinfo"   Content="msinfo32 (Sistema)"       Style="{StaticResource SideBtn}" Margin="0,0,8,6"/>
                                            <Button x:Name="BtnScEventvwr" Content="eventvwr (Eventos)"       Style="{StaticResource SideBtn}" Margin="0,0,8,6"/>
                                            <Button x:Name="BtnScAppwiz"   Content="appwiz.cpl (Programas)"   Style="{StaticResource SideBtn}" Margin="0,0,8,6"/>
                                            <Button x:Name="BtnScServices" Content="services.msc (Serviços)"  Style="{StaticResource SideBtn}" Margin="0,0,8,6"/>
                                        </WrapPanel>
                                    </StackPanel>
                                </Border>
                            </StackPanel>
                        </ScrollViewer>
                    </TabItem>
                </TabControl>
            </Grid>
        </Grid>

        <!-- Rodapé / Status -->
        <Border Grid.Row="2" Background="#0B1220" BorderBrush="#1E293B" BorderThickness="0,1,0,0" Padding="14,7">
            <DockPanel LastChildFill="True">
                <ProgressBar x:Name="ProgBar" DockPanel.Dock="Right" Width="150" Height="10" IsIndeterminate="False"
                             Visibility="Hidden" Background="#1E293B" Foreground="#38BDF8" Margin="12,0,0,0"/>
                <TextBlock x:Name="TxtStatus" Text="Pronto." Foreground="#94A3B8" FontSize="12" VerticalAlignment="Center"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader($xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)

# Mapeia controles
$ctrl = @{}
foreach ($name in @(
    'ChkDryRun','BadgeAdmin','TxtAdmin','CardHost','CardUser','CardDisk','CardMode',
    'TxtOutput','TxtStatus','ProgBar','BtnCopy','BtnClear',
    'BtnDiag','BtnHardware','BtnDrivers','BtnInventory',
    'BtnRoutes','BtnAdapters','BtnProxy','BtnConns','BtnFlushDns','BtnSpooler',
    'BtnTicket','BtnRestore','BtnReports','BtnLogs',
    'InpTcpHost','InpTcpPorts','BtnRunTcp','InpDnsDomain','BtnRunDnsCmp','InpTlsHost','BtnRunTls',
    'BtnScNcpa','BtnScMsinfo','BtnScEventvwr','BtnScAppwiz','BtnScServices'
)) {
    $ctrl[$name] = $window.FindName($name)
}

function Set-Busy {
    param([bool]$Busy, [string]$Message = 'Pronto.')
    $ctrl.TxtStatus.Text = $Message
    $ctrl.ProgBar.IsIndeterminate = $Busy
    $ctrl.ProgBar.Visibility = if ($Busy) { 'Visible' } else { 'Hidden' }
    $window.Cursor = if ($Busy) { 'Wait' } else { 'Arrow' }
    $window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
}

function Write-Out {
    param([string]$Text, [switch]$Replace)
    if ($Replace) { $ctrl.TxtOutput.Text = '' }
    if ($ctrl.TxtOutput.Text.Length -gt 0) { $ctrl.TxtOutput.AppendText("`r`n") }
    $ctrl.TxtOutput.AppendText($Text)
    $ctrl.TxtOutput.ScrollToEnd()
}

# Inicializa estado visual
$isAdm = Test-IsAdmin
if ($isAdm) {
    $ctrl.TxtAdmin.Text = 'Administrador'
    $ctrl.TxtAdmin.Foreground = '#4ADE80'
    $ctrl.BadgeAdmin.Background = '#14532D'
} else {
    $ctrl.TxtAdmin.Text = 'Sem elevação'
    $ctrl.TxtAdmin.Foreground = '#FBBF24'
    $ctrl.BadgeAdmin.Background = '#451A03'
}

$ctrl.ChkDryRun.IsChecked = $Script:DryRunFlag
function Update-ModeUi {
    $Script:DryRunFlag = [bool]$ctrl.ChkDryRun.IsChecked
    if ($Script:DryRunFlag) {
        $ctrl.CardMode.Text = 'DRY-RUN'
        $ctrl.CardMode.Foreground = '#FBBF24'
    } else {
        $ctrl.CardMode.Text = 'NORMAL'
        $ctrl.CardMode.Foreground = '#4ADE80'
    }
}
Update-ModeUi
$ctrl.ChkDryRun.Add_Click({ Update-ModeUi })

# Preenche card de Disco C: rapidamente
try {
    $d = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue
    if ($d -and $d.Size -gt 0) {
        $pct = [math]::Round(($d.FreeSpace / $d.Size) * 100, 1)
        $gb  = [math]::Round($d.FreeSpace / 1GB, 1)
        $ctrl.CardDisk.Text = "$gb GB ($pct%)"
        $ctrl.CardDisk.Foreground = if ($pct -lt 10) { '#F87171' } elseif ($pct -lt 20) { '#FBBF24' } else { '#4ADE80' }
    }
} catch {}

Write-Out -Replace -Text "=== SuporteKit GUI v$($Script:Version) ===`r`nLog da sessão: $($Script:LogFile)`r`nSelecione uma ação na barra lateral ou abra 'Ferramentas Rápidas'."
Write-AuditLog -Action 'GUI Sessão' -Result 'Iniciada' -Details "Admin=$isAdm | DryRun=$($Script:DryRunFlag)"

# ==============================================================================
# Handlers dos botões
# ==============================================================================
$ctrl.BtnClear.Add_Click({ $ctrl.TxtOutput.Text = '' })
$ctrl.BtnCopy.Add_Click({
    if ($ctrl.TxtOutput.Text) {
        [System.Windows.Clipboard]::SetText($ctrl.TxtOutput.Text)
        $ctrl.TxtStatus.Text = 'Saída copiada para a área de transferência.'
    }
})

$ctrl.BtnDiag.Add_Click({
    Set-Busy $true 'Executando diagnóstico rápido...'
    try {
        if ($Script:DryRunFlag) {
            Write-Out -Replace -Text "[DRY-RUN] Coletaria dados do sistema, rede (IP/Gateway/DNS) e ping/TCP:443 para 1.1.1.1 e 8.8.8.8."
            Write-AuditLog -Action 'GUI Diagnóstico rápido' -Result 'Simulado'
        } else {
            $sys  = Get-SystemSummary
            $nets = @(Get-NetworkSnapshot)
            $out  = "=== DIAGNÓSTICO RÁPIDO ===`r`n"
            $out += "Hostname      : $($sys.Hostname)`r`n"
            $out += "Windows       : $($sys.Windows) $($sys.VersaoDisplay) (Build $($sys.Build), $($sys.Arquitetura))`r`n"
            $out += "Modelo        : $($sys.Fabricante) $($sys.Modelo)`r`n"
            $out += "Serial (BIOS) : $($sys.SerialBIOS)`r`n"
            $out += "Uptime        : $($sys.Uptime) (último boot: $($sys.UltimoBoot))`r`n"
            $out += "Disco C:      : $($sys.DiscoC_LivreGB) GB livres de $($sys.DiscoC_TotalGB) GB ($($sys.DiscoC_LivrePct)%)`r`n`r`n"
            $out += "--- Rede ---`r`n"
            $out += ($nets | Format-Table Interface, Status, IPv4, Gateway, DNS -AutoSize | Out-String)
            Write-Out -Replace -Text $out
            Write-AuditLog -Action 'GUI Diagnóstico rápido' -Result 'Sucesso'
        }
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
        Write-AuditLog -Action 'GUI Diagnóstico rápido' -Result 'Erro' -Details $_.Exception.Message
    } finally { Set-Busy $false 'Diagnóstico concluído.' }
})

$ctrl.BtnHardware.Add_Click({
    Set-Busy $true 'Consultando saúde de discos e bateria...'
    try {
        if (-not $Script:HwLoaded) { throw 'HardwareModule.ps1 não carregado.' }
        if ($Script:DryRunFlag) {
            Write-Out -Replace -Text '[DRY-RUN] Consultaria Get-PhysicalDisk, Get-StorageReliabilityCounter e powercfg /batteryreport.'
            Write-AuditLog -Action 'GUI Saúde de hardware' -Result 'Simulado'
        } else {
            $hw = Get-HardwareHealthData
            $out = "=== SAÚDE DE HARDWARE ===`r`n"
            $out += ($hw.Discos | Format-Table Nome, Tipo, TamanhoGB, StatusSaude, TemperaturaC, DesgastePct, ErrosLeitura, ErrosEscrita -AutoSize | Out-String)
            if ($hw.TemBateria) {
                $out += "`r`n--- Bateria ---`r`n"
                $out += ($hw.Baterias | Format-Table Nome, Status, CargaPct, DesignCapacity, FullCharge -AutoSize | Out-String)
            } else {
                $out += "`r`nNenhuma bateria detectada (desktop/VM)."
            }
            Write-Out -Replace -Text $out
            Write-AuditLog -Action 'GUI Saúde de hardware' -Result 'Sucesso'
        }
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
        Write-AuditLog -Action 'GUI Saúde de hardware' -Result 'Erro' -Details $_.Exception.Message
    } finally { Set-Busy $false 'Saúde de hardware concluída.' }
})

$ctrl.BtnDrivers.Add_Click({
    Set-Busy $true 'Verificando drivers e reboot pendente...'
    try {
        if (-not $Script:HwLoaded) { throw 'HardwareModule.ps1 não carregado.' }
        $drv = Get-DriversAndRebootData
        $out = "=== DRIVERS E REINICIALIZAÇÃO PENDENTE ===`r`n"
        $out += "Reboot pendente: $(if ($drv.ReinicializacaoPend) { 'SIM - ' + ($drv.MotivosRebootPendente -join '; ') } else { 'Não' })`r`n`r`n"
        if ($drv.DispositivosComErro.Count -gt 0) {
            $out += ($drv.DispositivosComErro | Format-Table FriendlyName, Class, Status, Problem -AutoSize | Out-String)
        } else {
            $out += 'Nenhum dispositivo presente com erro encontrado.'
        }
        Write-Out -Replace -Text $out
        Write-AuditLog -Action 'GUI Drivers e reboot' -Result 'Sucesso'
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
    } finally { Set-Busy $false 'Verificação concluída.' }
})

$ctrl.BtnInventory.Add_Click({
    Set-Busy $true 'Lendo softwares e atualizações...'
    try {
        $regPaths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $apps = @()
        foreach ($rp in $regPaths) {
            if (Test-Path -Path $rp) {
                $apps += Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue |
                    Where-Object { $_.PSObject.Properties['DisplayName'] -and -not [string]::IsNullOrWhiteSpace($_.DisplayName) } |
                    ForEach-Object {
                        [PSCustomObject]@{
                            Nome       = $_.DisplayName
                            Versao     = if ($_.PSObject.Properties['DisplayVersion']) { $_.DisplayVersion } else { '' }
                            Fabricante = if ($_.PSObject.Properties['Publisher'])      { $_.Publisher }      else { '' }
                        }
                    }
            }
        }
        $apps = @($apps | Sort-Object Nome -Unique)
        $out = "=== INVENTÁRIO RÁPIDO ($($apps.Count) softwares) ===`r`n"
        $out += ($apps | Format-Table Nome, Versao, Fabricante -AutoSize | Out-String)
        Write-Out -Replace -Text $out
        Write-AuditLog -Action 'GUI Inventário' -Result 'Sucesso' -Details "Softwares=$($apps.Count)"
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
    } finally { Set-Busy $false 'Inventário carregado.' }
})

$ctrl.BtnRoutes.Add_Click({
    Set-Busy $true 'Consultando rotas IPv4...'
    try {
        $ifM = @{}
        Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $ifM[$_.InterfaceIndex] = $_.InterfaceMetric }
        $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop |
            Where-Object { $_.NextHop -ne '0.0.0.0' -or $_.DestinationPrefix -eq '0.0.0.0/0' } |
            Sort-Object RouteMetric, DestinationPrefix |
            ForEach-Object {
                [PSCustomObject]@{
                    Destino = $_.DestinationPrefix; NextHop = $_.NextHop; Interface = $_.InterfaceAlias
                    MetricaRota = $_.RouteMetric; MetricaIf = if ($ifM.ContainsKey($_.InterfaceIndex)) { $ifM[$_.InterfaceIndex] } else { 'N/A' }
                }
            })
        $out = "=== ROTAS IPv4 ATIVAS ($($routes.Count)) ===`r`n" + ($routes | Format-Table Destino, NextHop, Interface, MetricaRota, MetricaIf -AutoSize | Out-String)
        Write-Out -Replace -Text $out
        Write-AuditLog -Action 'GUI Rotas' -Result 'Sucesso'
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
    } finally { Set-Busy $false 'Rotas carregadas.' }
})

$ctrl.BtnAdapters.Add_Click({
    Set-Busy $true 'Listando adaptadores e VPN...'
    try {
        $ads = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop |
            Where-Object { $_.InterfaceDescription -and $_.Name -notmatch '^Microsoft Kernel Debug|^Teredo|^6to4|^IP-HTTPS' } |
            ForEach-Object {
                $ips = (Get-NetIPAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress }) -join ', '
                [PSCustomObject]@{ Nome = $_.Name; Status = $_.Status; MAC = $_.MacAddress; IPv4 = if ($ips) { $ips } else { 'N/A' }; Link = $_.LinkSpeed; Driver = $_.DriverVersion }
            })
        Write-Out -Replace -Text ("=== ADAPTADORES E VPN ($($ads.Count)) ===`r`n" + ($ads | Format-Table -AutoSize | Out-String))
        Write-AuditLog -Action 'GUI Adaptadores' -Result 'Sucesso'
    } catch { Write-Out -Text "[ERRO] $($_.Exception.Message)" }
    finally { Set-Busy $false 'Adaptadores listados.' }
})

$ctrl.BtnProxy.Add_Click({
    Set-Busy $true 'Consultando proxy...'
    try {
        $wh = (& netsh.exe winhttp show proxy 2>&1) -join "`r`n"
        $in = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        $out = "=== PROXY ===`r`n--- WinHTTP ---`r`n$wh`r`n`r`n--- WinINET ---`r`n"
        $out += "ProxyEnable : $([bool]$in.ProxyEnable)`r`nProxyServer : $($in.ProxyServer)`r`nPAC         : $($in.AutoConfigURL)`r`nWPAD        : $([bool]$in.AutoDetect)`r`n"
        Write-Out -Replace -Text $out
        Write-AuditLog -Action 'GUI Proxy' -Result 'Sucesso'
    } catch { Write-Out -Text "[ERRO] $($_.Exception.Message)" }
    finally { Set-Busy $false 'Proxy consultado.' }
})

$ctrl.BtnConns.Add_Click({
    Set-Busy $true 'Listando conexões TCP...'
    try {
        $procs = @{}; Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
        $conns = @(Get-NetTCPConnection -State Listen, Established -ErrorAction Stop |
            Sort-Object State, LocalPort |
            ForEach-Object {
                [PSCustomObject]@{ Estado = $_.State; Local = "$($_.LocalAddress):$($_.LocalPort)"; Remoto = "$($_.RemoteAddress):$($_.RemotePort)"; PID = $_.OwningProcess; Processo = if ($procs.ContainsKey($_.OwningProcess)) { $procs[$_.OwningProcess] } else { 'N/A' } }
            })
        Write-Out -Replace -Text ("=== CONEXÕES TCP ($($conns.Count)) ===`r`n" + ($conns | Select-Object -First 80 | Format-Table -AutoSize | Out-String))
        Write-AuditLog -Action 'GUI Conexões TCP' -Result 'Sucesso'
    } catch { Write-Out -Text "[ERRO] $($_.Exception.Message)" }
    finally { Set-Busy $false 'Conexões listadas.' }
})

$ctrl.BtnFlushDns.Add_Click({
    Set-Busy $true 'Limpando cache DNS...'
    try {
        if ($Script:DryRunFlag) {
            Write-Out -Replace -Text '[DRY-RUN] Executaria Clear-DnsClientCache e Resolve-DnsName google.com / cloudflare.com / microsoft.com.'
            Write-AuditLog -Action 'GUI Flush DNS' -Result 'Simulado'
        } else {
            try { Clear-DnsClientCache -ErrorAction Stop } catch { ipconfig /flushdns | Out-Null }
            $res = foreach ($d in @('google.com', 'cloudflare.com', 'microsoft.com')) {
                try {
                    $ip = (Resolve-DnsName -Name $d -Type A -ErrorAction Stop | Where-Object { $_.Type -eq 'A' } | Select-Object -First 1).IPAddress
                    [PSCustomObject]@{ Dominio = $d; Status = 'OK'; IP = $ip }
                } catch { [PSCustomObject]@{ Dominio = $d; Status = 'FALHOU'; IP = $_.Exception.Message } }
            }
            Write-Out -Replace -Text ("=== CACHE DNS LIMPO ===`r`n" + ($res | Format-Table -AutoSize | Out-String))
            Write-AuditLog -Action 'GUI Flush DNS' -Result 'Sucesso'
        }
    } catch { Write-Out -Text "[ERRO] $($_.Exception.Message)" }
    finally { Set-Busy $false 'DNS atualizado.' }
})

$ctrl.BtnSpooler.Add_Click({
    $ans = [System.Windows.MessageBox]::Show('Deseja reiniciar o serviço Spooler de impressão?', 'Confirmação', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    Set-Busy $true 'Reiniciando Spooler...'
    try {
        if ($Script:DryRunFlag) {
            Write-Out -Replace -Text '[DRY-RUN] Executaria Restart-Service -Name Spooler -Force.'
            Write-AuditLog -Action 'GUI Spooler' -Result 'Simulado'
        } else {
            Restart-Service -Name 'Spooler' -Force -ErrorAction Stop
            $st = (Get-Service -Name 'Spooler').Status
            Write-Out -Replace -Text "[OK] Serviço Spooler reiniciado. Status atual: $st"
            Write-AuditLog -Action 'GUI Spooler' -Result 'Sucesso'
        }
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
        Write-AuditLog -Action 'GUI Spooler' -Result 'Erro' -Details $_.Exception.Message
    } finally { Set-Busy $false 'Pronto.' }
})

$ctrl.BtnTicket.Add_Click({
    Set-Busy $true 'Gerando pacote completo para ticket (HTML/TXT/JSON/ZIP)...'
    try {
        $extra = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Script:BaseDir 'SuporteKit.ps1')`"", '-Action', 'TicketPackage', '-CreateZip', '-Quiet')
        if ($Script:DryRunFlag) { $extra += '-DryRun' }
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $extra -Wait -NoNewWindow -PassThru
        if ($p.ExitCode -eq 0) {
            $latest = Get-ChildItem -LiteralPath $Script:ReportDir -Filter 'Ticket_*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 4
            $msg = if ($Script:DryRunFlag) {
                "[DRY-RUN] Pacote TicketPackage (-CreateZip) simulado com sucesso. Nenhum arquivo foi criado."
            } else {
                "=== PACOTE GERADO EM reports\ ===`r`n" + (($latest | ForEach-Object { "  • $($_.Name)" }) -join "`r`n")
            }
            Write-Out -Replace -Text $msg
            Write-AuditLog -Action 'GUI Pacote Ticket' -Result 'Sucesso'
        } else {
            Write-Out -Replace -Text "[ERRO] Coleta encerrou com código $($p.ExitCode). Verifique a pasta logs\."
        }
    } catch {
        Write-Out -Text "[ERRO] $($_.Exception.Message)"
    } finally { Set-Busy $false 'Pronto.' }
})

$ctrl.BtnRestore.Add_Click({
    Set-Busy $true 'Criando ponto de restauração...'
    try {
        if (-not $Script:HwLoaded) { throw 'HardwareModule.ps1 não carregado.' }
        if ($Script:DryRunFlag) {
            Write-Out -Replace -Text '[DRY-RUN] Criaria ponto de restauração (Checkpoint-Computer).'
        } else {
            $ok = New-SupportRestorePoint
            Write-Out -Replace -Text (if ($ok) { '[OK] Ponto de restauração criado com sucesso.' } else { '[AVISO] Não foi possível criar o ponto. Verifique logs\ e Proteção do Sistema.' })
        }
    } catch { Write-Out -Text "[ERRO] $($_.Exception.Message)" }
    finally { Set-Busy $false 'Pronto.' }
})

$ctrl.BtnReports.Add_Click({
    Initialize-Directory -Path $Script:ReportDir
    Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($Script:ReportDir)`""
})
$ctrl.BtnLogs.Add_Click({
    Initialize-Directory -Path $Script:LogDir
    Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($Script:LogDir)`""
})

# Ferramentas Rápidas
$ctrl.BtnRunTcp.Add_Click({
    $target = $ctrl.InpTcpHost.Text.Trim()
    $ports  = $ctrl.InpTcpPorts.Text -split '[,;\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 1 -and $_ -le 65535 } | Select-Object -Unique
    if (-not $target -or -not $ports) { return }
    Set-Busy $true "Testando TCP em $target..."
    try {
        $rows = foreach ($port in $ports) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $st = 'FECHADA/TIMEOUT'; $c = $null
            try {
                $c = New-Object System.Net.Sockets.TcpClient
                $a = $c.BeginConnect($target, $port, $null, $null)
                if ($a.AsyncWaitHandle.WaitOne(2000, $false)) { $c.EndConnect($a); $st = 'ABERTA' }
            } catch { $st = 'RECUSADA' } finally { $sw.Stop(); if ($c) { $c.Close() } }
            [PSCustomObject]@{ Destino = $target; Porta = $port; Status = $st; LatenciaMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1) }
        }
        Write-Out -Replace -Text ("=== TESTE DE PORTAS TCP ($target) ===`r`n" + ($rows | Format-Table -AutoSize | Out-String))
        [System.Windows.MessageBox]::Show(($rows | Format-Table -AutoSize | Out-String), "Resultado TCP - $target", 'OK', 'Information') | Out-Null
    } finally { Set-Busy $false 'Pronto.' }
})

$ctrl.BtnRunDnsCmp.Add_Click({
    $dom = $ctrl.InpDnsDomain.Text.Trim()
    if (-not $dom) { return }
    Set-Busy $true "Comparando DNS para $dom..."
    try {
        $local = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } | ForEach-Object { $_.ServerAddresses } | Select-Object -Unique)
        $servers = @($local | ForEach-Object { [PSCustomObject]@{ Origem = 'Local'; Server = $_ } }) +
                   @([PSCustomObject]@{ Origem = 'Externo'; Server = '1.1.1.1' }, [PSCustomObject]@{ Origem = 'Externo'; Server = '8.8.8.8' })
        $rows = foreach ($s in $servers) {
            $ans = try {
                (Resolve-DnsName -Name $dom -Type A -Server $s.Server -ErrorAction Stop | Where-Object { $_.Type -eq 'A' } | ForEach-Object { $_.IPAddress }) -join ', '
            } catch { "ERRO: $($_.Exception.Message)" }
            [PSCustomObject]@{ Origem = $s.Origem; Servidor = $s.Server; Resposta = $ans }
        }
        $txt = "=== COMPARATIVO DNS ($dom) ===`r`n" + ($rows | Format-Table -AutoSize | Out-String)
        Write-Out -Replace -Text $txt
        [System.Windows.MessageBox]::Show($txt, "Comparativo DNS - $dom", 'OK', 'Information') | Out-Null
    } finally { Set-Busy $false 'Pronto.' }
})

$ctrl.BtnRunTls.Add_Click({
    $hp = $ctrl.InpTlsHost.Text.Trim()
    if (-not $hp) { return }
    $parts = $hp -split ':'
    $h = $parts[0]; $p = if ($parts.Count -ge 2 -and $parts[1] -match '^\d+$') { [int]$parts[1] } else { 443 }
    Set-Busy $true "Inspecionando TLS em ${h}:${p}..."
    $tcp = $null; $ssl = $null
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $a = $tcp.BeginConnect($h, $p, $null, $null)
        if (-not $a.AsyncWaitHandle.WaitOne(4000, $false)) { throw 'Timeout de conexão.' }
        $tcp.EndConnect($a)
        $script:TlsErr = $null
        $cb = { param($s,$c,$ch,$e) $script:TlsErr = $e; return $true }
        $ssl = New-Object System.Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        $ssl.AuthenticateAsClient($h)
        $leaf = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
        $days = [math]::Floor(($leaf.NotAfter - (Get-Date)).TotalDays)
        $san  = ($leaf.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' } | ForEach-Object { $_.Format($false) }) -join '; '
        $txt  = "=== CERTIFICADO TLS (${h}:${p}) ===`r`nSubject  : $($leaf.Subject)`r`nEmissor  : $($leaf.Issuer)`r`nExpira   : $($leaf.NotAfter.ToString('yyyy-MM-dd HH:mm:ss')) ($days dias)`r`nProtocolo: $($ssl.SslProtocol)`r`nSAN      : $san`r`nErros TLS: $($script:TlsErr)"
        Write-Out -Replace -Text $txt
        [System.Windows.MessageBox]::Show($txt, "Certificado TLS - ${h}:${p}", 'OK', 'Information') | Out-Null
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Erro TLS', 'OK', 'Error') | Out-Null
    } finally {
        if ($ssl) { $ssl.Dispose() }
        if ($tcp) { $tcp.Close() }
        Set-Busy $false 'Pronto.'
    }
})

$ctrl.BtnScNcpa.Add_Click({     Start-Process 'ncpa.cpl' })
$ctrl.BtnScMsinfo.Add_Click({   Start-Process 'msinfo32.exe' })
$ctrl.BtnScEventvwr.Add_Click({ Start-Process 'eventvwr.msc' })
$ctrl.BtnScAppwiz.Add_Click({   Start-Process 'appwiz.cpl' })
$ctrl.BtnScServices.Add_Click({ Start-Process 'services.msc' })

$window.Add_Closed({
    Write-AuditLog -Action 'GUI Sessão' -Result 'Encerrada'
})

[void]$window.ShowDialog()
