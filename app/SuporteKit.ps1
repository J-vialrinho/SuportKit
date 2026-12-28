<#
.SYNOPSIS
    SuporteKit - Ferramenta interativa de suporte e configuração de máquinas Windows (N1/N2/Bancada).

.DESCRIPTION
    Fornece diagnóstico rápido, coleta de pacote para ticket (.txt/.json), manutenção de rede/impressão,
    checagem de integridade do Windows, atalhos administrativos e inventário rápido sem travar o console.
    Todas as ações são auditadas em arquivo .log por execução.

.PARAMETER DryRun
    Executa em modo simulação: apenas exibe as ações/comandos que seriam executados, sem alterar o sistema.

.PARAMETER LogPath
    Caminho opcional para a pasta de logs. Padrão: ".\logs" ao lado do script.

.PARAMETER ReportPath
    Caminho opcional para a pasta de relatórios. Padrão: ".\reports" ao lado do script.

.EXAMPLE
    .\SuporteKit.ps1
    Inicia o menu interativo em modo Normal.

.EXAMPLE
    .\SuporteKit.ps1 -DryRun
    Inicia o menu interativo em modo simulação (sem alterações no sistema).
#>

[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$LogPath = "",
    [string]$ReportPath = "",
    [ValidateSet('Menu', 'QuickDiagnostics', 'TicketPackage', 'HardwareHealth', 'DriversAndReboot', 'Cleanup', 'FlushDns', 'RestartSpooler', 'RestorePoint')]
    [string]$Action = 'Menu',
    [switch]$Quiet,
    [switch]$CreateZip
)

# Garante UTF-8 no console e nos fluxos de saída (compatível com PS 5.1 e PS 7+)
try {
    $null = chcp 65001
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::InputEncoding  = [System.Text.Encoding]::UTF8
    $OutputEncoding           = [System.Text.Encoding]::UTF8
} catch {
    # Ignora se o host não permitir alteração de encoding
}

# Ajusta o tamanho da janela do console para melhor leitura (quando suportado)
try {
    $Host.UI.RawUI.WindowTitle = 'SuporteKit - Central de Suporte Windows'
    $raw = $Host.UI.RawUI
    $targetW = 112
    $targetH = 42
    $maxW = $raw.MaxPhysicalWindowSize.Width
    $maxH = $raw.MaxPhysicalWindowSize.Height
    $newW = [Math]::Min($targetW, $maxW)
    $newH = [Math]::Min($targetH, $maxH)
    if ($newW -ge 80 -and $newH -ge 25) {
        $buf = $raw.BufferSize
        $buf.Width  = [Math]::Max($buf.Width, $newW)
        $buf.Height = [Math]::Max($buf.Height, 1000)
        $raw.BufferSize = $buf
        $raw.WindowSize = New-Object System.Management.Automation.Host.Size($newW, $newH)
    }
} catch {
    # Ignora em hosts não interativos ou que gerenciam tamanho externamente
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ==============================================================================
# Configurações globais e diretórios
# ==============================================================================
$Script:Version    = '1.2.0'
$Script:BaseDir    = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$Script:RootDir    = if ((Split-Path -Leaf $Script:BaseDir) -eq 'app') { Split-Path -Parent $Script:BaseDir } else { $Script:BaseDir }
$Script:NetModule  = Join-Path $Script:BaseDir 'NetworkModule.ps1'
$Script:HwModule   = Join-Path $Script:BaseDir 'HardwareModule.ps1'
$Script:RepModule  = Join-Path $Script:BaseDir 'ReportModule.ps1'
$Script:LogDir     = if ([string]::IsNullOrWhiteSpace($LogPath))    { Join-Path $Script:RootDir 'logs' }    else { $LogPath }
$Script:ReportDir  = if ([string]::IsNullOrWhiteSpace($ReportPath)) { Join-Path $Script:RootDir 'reports' } else { $ReportPath }
$Script:Mode       = if ($DryRun) { 'DryRun' } else { 'Normal' }
$Script:HostName   = $env:COMPUTERNAME
$Script:UserName   = if ($env:USERDOMAIN) { "$($env:USERDOMAIN)\$($env:USERNAME)" } else { $env:USERNAME }
$Script:SessionId  = (Get-Date -Format 'yyyyMMdd_HHmmss')
$Script:LogFile    = Join-Path $Script:LogDir "SuporteKit_$($Script:SessionId).log"

# Garante criação da pasta de logs (sempre ativa para auditoria)
function Initialize-Directory {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

# Escreve linha de auditoria no .log da execução
function Write-AuditLog {
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][string]$Result,
        [string]$Details = ''
    )
    try {
        Initialize-Directory -Path $Script:LogDir
        $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $safeDetails = if ($Details) { " | Detalhes: $($Details -replace '\r?\n', ' ')" } else { '' }
        $line = "[$timestamp] Host=$($Script:HostName) | Usuario=$($Script:UserName) | Modo=$($Script:Mode) | Opcao=$Action | Resultado=$Result$safeDetails"
        Add-Content -LiteralPath $Script:LogFile -Value $line -Encoding UTF8
    } catch {
        Write-Host "[AVISO] Falha ao gravar log de auditoria: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
}

# Helpers visuais
$Script:UiWidth = 98

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    $line = '═' * $Script:UiWidth
    Write-Host ''
    Write-Host "╔$line╗" -ForegroundColor Cyan
    Write-Host ("║  {0,-96}║" -f $Title) -ForegroundColor White
    Write-Host "╚$line╝" -ForegroundColor Cyan
}

function Write-Banner {
    $logo = @(
        '  ███████╗██╗   ██╗██████╗  ██████╗ ██████╗ ████████╗███████╗██╗  ██╗██╗████████╗',
        '  ██╔════╝██║   ██║██╔══██╗██╔═══██╗██╔══██╗╚══██╔══╝██╔════╝██║ ██╔╝██║╚══██╔══╝',
        '  ███████╗██║   ██║██████╔╝██║   ██║██████╔╝   ██║   █████╗  █████╔╝ ██║   ██║   ',
        '  ╚════██║██║   ██║██╔═══╝ ██║   ██║██╔══██╗   ██║   ██╔══╝  ██╔═██╗ ██║   ██║   ',
        '  ███████║╚██████╔╝██║     ╚██████╔╝██║  ██║   ██║   ███████╗██║  ██╗██║   ██║   ',
        '  ╚══════╝ ╚═════╝ ╚═╝      ╚═════╝ ╚═╝  ╚═╝   ╚═╝   ╚══════╝╚═╝  ╚═╝╚═╝   ╚═╝   '
    )
    Write-Host ''
    for ($i = 0; $i -lt $logo.Count; $i++) {
        $color = if ($i -lt 3) { 'Cyan' } else { 'DarkCyan' }
        Write-Host $logo[$i] -ForegroundColor $color
    }
    Write-Host ("  Central de Suporte, Diagnóstico e Configuração Windows  •  v{0}  •  Bancada / N1 / N2" -f $Script:Version) -ForegroundColor DarkGray
    Write-Host ''
}

function Write-MenuItem {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Title,
        [string]$Desc = '',
        [ConsoleColor]$KeyColor = 'Cyan'
    )
    Write-Host '  ║  ' -NoNewline -ForegroundColor DarkCyan
    Write-Host "[$Key]" -NoNewline -ForegroundColor $KeyColor
    Write-Host ("  {0,-32}" -f $Title) -NoNewline -ForegroundColor White
    if ($Desc) {
        Write-Host ("{0,-59}" -f $Desc) -NoNewline -ForegroundColor Gray
    } else {
        Write-Host (' ' * 59) -NoNewline
    }
    Write-Host '║' -ForegroundColor DarkCyan
}

function Write-Info    { param([string]$Message) Write-Host "[INFO] $Message" -ForegroundColor Gray }
function Write-Ok      { param([string]$Message) Write-Host "[OK]   $Message" -ForegroundColor Green }
function Write-WarnMsg { param([string]$Message) Write-Host "[AVISO] $Message" -ForegroundColor Yellow }
function Write-ErrMsg  { param([string]$Message) Write-Host "[ERRO] $Message" -ForegroundColor Red }
function Write-DryMsg  { param([string]$Message) Write-Host "[DRY-RUN] $Message" -ForegroundColor Magenta }

function Test-IsAdmin {
    try {
        $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Pause-Menu {
    Write-Host ''
    Read-Host 'Pressione ENTER para voltar ao menu' | Out-Null
}

function Confirm-Action {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [switch]$RequireSim
    )
    if ($RequireSim) {
        $resp = Read-Host "$Prompt (digite SIM para confirmar)"
        return ($resp.Trim().ToUpper() -eq 'SIM')
    } else {
        $resp = Read-Host "$Prompt (S/N)"
        return ($resp.Trim().ToUpper() -in @('S', 'SIM', 'Y', 'YES'))
    }
}

# Executa ou simula um comando externo/ação
function Invoke-PlannedStep {
    param(
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$CommandDisplay,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock
    )
    if ($DryRun) {
        Write-DryMsg "$Description"
        Write-Host "          Comando: $CommandDisplay" -ForegroundColor DarkMagenta
        return $null
    } else {
        Write-Info $Description
        return & $ScriptBlock
    }
}

# ==============================================================================
# Funções de coleta reutilizáveis
# ==============================================================================
function Get-SystemSummary {
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'"

    $uptimeSpan = (Get-Date) - $os.LastBootUpTime
    $uptimeText = '{0}d {1}h {2}m' -f $uptimeSpan.Days, $uptimeSpan.Hours, $uptimeSpan.Minutes

    $displayVersion = ''
    try {
        $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        if ($cv.PSObject.Properties['DisplayVersion']) {
            $displayVersion = $cv.DisplayVersion
        } elseif ($cv.PSObject.Properties['ReleaseId']) {
            $displayVersion = $cv.ReleaseId
        }
    } catch {}

    $freeGB  = if ($disk) { [math]::Round($disk.FreeSpace / 1GB, 2) } else { 0 }
    $totalGB = if ($disk) { [math]::Round($disk.Size / 1GB, 2) } else { 0 }
    $pctFree = if ($disk -and $disk.Size -gt 0) { [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1) } else { 0 }

    return [PSCustomObject]@{
        Hostname       = $Script:HostName
        Usuario        = $Script:UserName
        DataHora       = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Windows        = $os.Caption
        VersaoDisplay  = $displayVersion
        Build          = $os.BuildNumber
        Arquitetura    = $os.OSArchitecture
        Fabricante     = $cs.Manufacturer
        Modelo         = $cs.Model
        SerialBIOS     = $bios.SerialNumber
        UltimoBoot     = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss')
        Uptime         = $uptimeText
        DiscoC_LivreGB = $freeGB
        DiscoC_TotalGB = $totalGB
        DiscoC_LivrePct= $pctFree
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
    return $result
}

function Test-ConnectivityTarget {
    param(
        [Parameter(Mandatory)][string]$Target,
        [int]$TcpPort = 443,
        [int]$TimeoutMs = 2000
    )
    $pingOk = $false
    try {
        $pingOk = Test-Connection -ComputerName $Target -Count 2 -Quiet -ErrorAction SilentlyContinue
    } catch {
        $pingOk = $false
    }

    $tcpOk = $false
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($Target, $TcpPort, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $client.EndConnect($async)
            $tcpOk = $true
        }
    } catch {
        $tcpOk = $false
    } finally {
        if ($client) { $client.Close() }
    }

    return [PSCustomObject]@{
        Destino = $Target
        Ping    = if ($pingOk) { 'OK' } else { 'FALHOU' }
        TCPPort = $TcpPort
        TCP     = if ($tcpOk) { 'OK' } else { 'FALHOU' }
    }
}

# ==============================================================================
# Opção [1] Diagnóstico rápido
# ==============================================================================
function Invoke-QuickDiagnostics {
    Write-Section '1. Diagnóstico Rápido'

    if ($DryRun) {
        Write-DryMsg 'Coletaria informações do sistema (Win32_OperatingSystem, Win32_ComputerSystem, Win32_BIOS, Win32_LogicalDisk C:).'
        Write-DryMsg 'Coletaria IPv4, Gateway e DNS via Get-NetIPConfiguration.'
        Write-DryMsg 'Testaria conectividade Ping e TCP:443 para 1.1.1.1 e 8.8.8.8.'
        Write-AuditLog -Action '[1] Diagnóstico rápido' -Result 'Simulado' -Details 'Modo DryRun'
        return
    }

    try {
        $sys = Get-SystemSummary
        Write-Host "`n--- Sistema & Hardware ---" -ForegroundColor White
        Write-Host ("  Hostname      : {0}" -f $sys.Hostname)
        Write-Host ("  Windows       : {0} {1} (Build {2}, {3})" -f $sys.Windows, $sys.VersaoDisplay, $sys.Build, $sys.Arquitetura)
        Write-Host ("  Modelo        : {0} {1}" -f $sys.Fabricante, $sys.Modelo)
        Write-Host ("  Serial (BIOS) : {0}" -f $sys.SerialBIOS)
        Write-Host ("  Uptime        : {0} (último boot: {1})" -f $sys.Uptime, $sys.UltimoBoot)
        $diskColor = if ($sys.DiscoC_LivrePct -lt 10) { 'Red' } elseif ($sys.DiscoC_LivrePct -lt 20) { 'Yellow' } else { 'Green' }
        Write-Host ("  Disco C:      : {0} GB livres de {1} GB ({2}%)" -f $sys.DiscoC_LivreGB, $sys.DiscoC_TotalGB, $sys.DiscoC_LivrePct) -ForegroundColor $diskColor

        Write-Host "`n--- Rede (IP / Gateway / DNS) ---" -ForegroundColor White
        $nets = @(Get-NetworkSnapshot)
        if ($nets.Count -gt 0) {
            $nets | Format-Table Interface, Status, IPv4, Gateway, DNS -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
        } else {
            Write-WarnMsg 'Nenhum adaptador de rede ativo encontrado.'
        }

        Write-Host '--- Conectividade Externa (Ping / TCP 443) ---' -ForegroundColor White
        $tests = @(
            Test-ConnectivityTarget -Target '1.1.1.1' -TcpPort 443
            Test-ConnectivityTarget -Target '8.8.8.8' -TcpPort 443
        )
        $tests | Format-Table Destino, Ping, TCPPort, TCP -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

        Write-Ok 'Diagnóstico rápido concluído.'
        Write-AuditLog -Action '[1] Diagnóstico rápido' -Result 'Sucesso' -Details "C: livre=$($sys.DiscoC_LivreGB)GB"
    } catch {
        Write-ErrMsg "Falha no diagnóstico rápido: $($_.Exception.Message)"
        Write-AuditLog -Action '[1] Diagnóstico rápido' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [2] Coletar pacote para ticket (.txt, .json, .html e .zip opcional)
# ==============================================================================
function Invoke-CollectTicketPackage {
    param(
        [switch]$AutoZip,
        [switch]$NonInteractive
    )
    Write-Section '2. Coletar Pacote para Ticket'

    $stamp    = Get-Date -Format 'yyyyMMdd_HHmmss'
    $baseName = "Ticket_$($Script:HostName)_$stamp"
    $txtFile  = Join-Path $Script:ReportDir "$baseName.txt"
    $jsonFile = Join-Path $Script:ReportDir "$baseName.json"
    $htmlFile = Join-Path $Script:ReportDir "$baseName.html"
    $zipFile  = Join-Path $Script:ReportDir "$baseName.zip"

    if ($DryRun) {
        Write-DryMsg "Criaria a pasta: $($Script:ReportDir)"
        Write-DryMsg 'Coletaria: resumo do sistema, Event Viewer (System/Application), serviços parados, adaptadores, saúde de disco/bateria e drivers/reboot.'
        Write-DryMsg "Geraria TXT : $txtFile"
        Write-DryMsg "Geraria JSON: $jsonFile"
        Write-DryMsg "Geraria HTML: $htmlFile"
        if ($AutoZip) {
            Write-DryMsg "Compactaria em ZIP (com .log da sessão): $zipFile"
        }
        Write-AuditLog -Action '[2] Coletar pacote para ticket' -Result 'Simulado' -Details 'Modo DryRun'
        return
    }

    try {
        Initialize-Directory -Path $Script:ReportDir
        Write-Info 'Coletando informações do sistema...'
        $sys = Get-SystemSummary

        Write-Info 'Coletando adaptadores de rede...'
        $adapters = Get-NetAdapter | Select-Object Name, InterfaceDescription, Status, MacAddress, LinkSpeed
        $netConfigs = Get-NetworkSnapshot

        Write-Info 'Coletando últimos erros críticos e erros do Event Viewer (System e Application)...'
        $events = @()
        try {
            $rawEvents = Get-WinEvent -FilterHashtable @{
                LogName = @('System', 'Application')
                Level   = @(1, 2)
            } -MaxEvents 25 -ErrorAction SilentlyContinue
            if ($rawEvents) {
                $events = @($rawEvents | ForEach-Object {
                    [PSCustomObject]@{
                        DataHora = $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
                        Log      = $_.LogName
                        Nivel    = $_.LevelDisplayName
                        ID       = $_.Id
                        Origem   = $_.ProviderName
                        Mensagem = (($_.Message -replace '\r?\n', ' ').Trim())
                    }
                })
            }
        } catch {
            Write-WarnMsg "Não foi possível ler todos os eventos: $($_.Exception.Message)"
        }

        Write-Info 'Verificando serviços parados relevantes...'
        $keyServices = @('Spooler', 'Dnscache', 'Dhcp', 'W32Time', 'Winmgmt', 'wuauserv', 'BITS', 'LanmanWorkstation', 'LanmanServer', 'EventLog')
        $stoppedServices = Get-Service | Where-Object {
            ($_.Status -ne 'Running') -and ($_.StartType -eq 'Automatic' -or $keyServices -contains $_.Name)
        } | Select-Object Name, DisplayName, Status, StartType | Sort-Object Name

        $hwData = if ($Script:HwModuleLoaded) {
            Write-Info 'Coletando saúde de discos e bateria...'
            Get-HardwareHealthData
        } else { $null }

        $drvData = if ($Script:HwModuleLoaded) {
            Write-Info 'Verificando drivers com erro e reinicialização pendente...'
            Get-DriversAndRebootData
        } else { $null }

        $tlsCerts = @()
        if ($Script:NetModuleLoaded -and (Get-Variable -Name 'NetAdvHistory' -Scope Script -ErrorAction SilentlyContinue)) {
            $tlsCerts = @($Script:NetAdvHistory | Where-Object { $_.Categoria -eq 'TLS' } | ForEach-Object { $_.Dados })
        }

        $package = [PSCustomObject]@{
            GeradoEm             = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            VersaoSuporteKit     = $Script:Version
            Sistema              = $sys
            ConfiguracoesRede    = $netConfigs
            AdaptadoresRede      = @($adapters)
            ServicosParados      = @($stoppedServices)
            EventosCriticosErros = @($events)
            Hardware             = $hwData
            DriversReboot        = $drvData
            CertificadosTLS      = @($tlsCerts)
        }

        # Salva JSON
        $package | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $jsonFile -Encoding UTF8

        # Monta TXT consolidado legível para colar no ticket
        $sb = New-Object System.Text.StringBuilder
        $null = $sb.AppendLine('========================================================================')
        $null = $sb.AppendLine("  SUPORTEKIT v$($Script:Version) - PACOTE DE DIAGNÓSTICO PARA TICKET")
        $null = $sb.AppendLine('========================================================================')
        $null = $sb.AppendLine("Gerado em : $($package.GeradoEm)")
        $null = $sb.AppendLine("Hostname  : $($sys.Hostname)")
        $null = $sb.AppendLine("Usuário   : $($sys.Usuario)")
        $null = $sb.AppendLine("Windows   : $($sys.Windows) $($sys.VersaoDisplay) (Build $($sys.Build), $($sys.Arquitetura))")
        $null = $sb.AppendLine("Hardware  : $($sys.Fabricante) $($sys.Modelo) | Serial: $($sys.SerialBIOS)")
        $null = $sb.AppendLine("Uptime    : $($sys.Uptime) (último boot: $($sys.UltimoBoot))")
        $null = $sb.AppendLine("Disco C:  : $($sys.DiscoC_LivreGB) GB livres de $($sys.DiscoC_TotalGB) GB ($($sys.DiscoC_LivrePct)%)")
        if ($drvData) {
            $null = $sb.AppendLine("Reboot P. : $(if ($drvData.ReinicializacaoPend) { 'SIM (' + ($drvData.MotivosRebootPendente -join '; ') + ')' } else { 'Não' })")
        }
        $null = $sb.AppendLine('')
        if ($hwData -and $hwData.Discos) {
            $null = $sb.AppendLine('--- DISCOS FÍSICOS / SMART ---')
            $null = $sb.AppendLine(($hwData.Discos | Format-Table Nome, Tipo, TamanhoGB, StatusSaude, TemperaturaC, DesgastePct -AutoSize | Out-String))
        }
        $null = $sb.AppendLine('--- CONFIGURAÇÕES DE REDE ---')
        $null = $sb.AppendLine(($netConfigs | Format-Table Interface, Status, IPv4, Gateway, DNS -AutoSize | Out-String))
        $null = $sb.AppendLine('--- ADAPTADORES DE REDE ---')
        $null = $sb.AppendLine(($adapters | Format-Table Name, Status, MacAddress, LinkSpeed -AutoSize | Out-String))
        $null = $sb.AppendLine('--- SERVIÇOS PARADOS RELEVANTES ---')
        if ($stoppedServices) {
            $null = $sb.AppendLine(($stoppedServices | Format-Table Name, DisplayName, Status, StartType -AutoSize | Out-String))
        } else {
            $null = $sb.AppendLine('Nenhum serviço crítico/automático parado encontrado.')
        }
        if ($drvData) {
            $null = $sb.AppendLine('')
            $null = $sb.AppendLine('--- DISPOSITIVOS COM ERRO ---')
            if ($drvData.DispositivosComErro.Count -gt 0) {
                $null = $sb.AppendLine(($drvData.DispositivosComErro | Format-Table FriendlyName, Class, Status, Problem -AutoSize | Out-String))
            } else {
                $null = $sb.AppendLine('Nenhum dispositivo presente com erro.')
            }
        }
        $null = $sb.AppendLine('')
        $null = $sb.AppendLine('--- ÚLTIMOS ERROS CRÍTICOS / ERROS (EVENT VIEWER) ---')
        if ($events.Count -gt 0) {
            foreach ($ev in $events) {
                $msgShort = if ($ev.Mensagem.Length -gt 220) { $ev.Mensagem.Substring(0, 220) + '...' } else { $ev.Mensagem }
                $null = $sb.AppendLine("[$($ev.DataHora)] [$($ev.Log)] $($ev.Nivel) (ID $($ev.ID)) - $($ev.Origem): $msgShort")
            }
        } else {
            $null = $sb.AppendLine('Nenhum erro crítico recente encontrado em System/Application.')
        }

        $sb.ToString() | Set-Content -LiteralPath $txtFile -Encoding UTF8

        $generatedFiles = @($txtFile, $jsonFile)
        if ($Script:RepModuleLoaded) {
            Export-TicketHtmlReport -Package $package -OutputPath $htmlFile
            $generatedFiles += $htmlFile
        }

        Write-Ok 'Pacote gerado com sucesso!'
        Write-Host "  TXT : $txtFile" -ForegroundColor Green
        Write-Host "  JSON: $jsonFile" -ForegroundColor Green
        if ($Script:RepModuleLoaded) {
            Write-Host "  HTML: $htmlFile" -ForegroundColor Green
        }

        $doZip = $AutoZip
        if (-not $doZip -and -not $NonInteractive -and $Script:RepModuleLoaded) {
            $doZip = Confirm-Action -Prompt 'Deseja compactar tudo em um único .zip (incluindo o .log da sessão)?'
        }

        if ($doZip -and $Script:RepModuleLoaded) {
            if (Compress-TicketPackage -Files $generatedFiles -ZipPath $zipFile -SessionLogPath $Script:LogFile) {
                Write-Ok "Pacote compactado: $zipFile"
            }
        }

        Write-AuditLog -Action '[2] Coletar pacote para ticket' -Result 'Sucesso' -Details "Arquivos: $baseName (.txt/.json/.html$(if ($doZip) { '/.zip' }))"
    } catch {
        Write-ErrMsg "Falha ao coletar pacote para ticket: $($_.Exception.Message)"
        Write-AuditLog -Action '[2] Coletar pacote para ticket' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [3] Limpar cache DNS e testar resolução
# ==============================================================================
function Invoke-FlushAndTestDns {
    Write-Section '3. Limpar Cache DNS e Testar Resolução'

    $domains = @('google.com', 'cloudflare.com', 'microsoft.com')

    try {
        Invoke-PlannedStep -Description 'Limpando cache DNS local...' -CommandDisplay 'Clear-DnsClientCache (equiv. ipconfig /flushdns)' -ScriptBlock {
            try {
                Clear-DnsClientCache -ErrorAction Stop
            } catch {
                ipconfig /flushdns | Out-Host
            }
            Write-Ok 'Cache DNS limpo.'
        } | Out-Null

        if ($DryRun) {
            foreach ($d in $domains) {
                Write-DryMsg "Testaria resolução DNS para: $d (Resolve-DnsName $d -Type A)"
            }
            Write-AuditLog -Action '[3] Limpar cache DNS' -Result 'Simulado' -Details 'Modo DryRun'
            return
        }

        Write-Info 'Testando resolução de nomes...'
        $results = foreach ($d in $domains) {
            try {
                $ans = Resolve-DnsName -Name $d -Type A -ErrorAction Stop | Where-Object { $_.Type -eq 'A' } | Select-Object -First 1
                [PSCustomObject]@{
                    Dominio   = $d
                    Status    = 'OK'
                    Endereco  = $ans.IPAddress
                }
            } catch {
                [PSCustomObject]@{
                    Dominio   = $d
                    Status    = 'FALHOU'
                    Endereco  = $_.Exception.Message
                }
            }
        }
        $results | Format-Table Dominio, Status, Endereco -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
        Write-AuditLog -Action '[3] Limpar cache DNS' -Result 'Sucesso' -Details ("Testados: " + ($domains -join ', '))
    } catch {
        Write-ErrMsg "Falha ao limpar/testar DNS: $($_.Exception.Message)"
        Write-AuditLog -Action '[3] Limpar cache DNS' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [4] Reiniciar Spooler de impressão
# ==============================================================================
function Invoke-RestartSpooler {
    Write-Section '4. Reiniciar Spooler de Impressão'
    Write-WarnMsg 'Esta ação interrompe momentaneamente o serviço de impressão.'

    if (-not (Confirm-Action -Prompt 'Deseja reiniciar o serviço Spooler?')) {
        Write-Info 'Operação cancelada pelo usuário.'
        Write-AuditLog -Action '[4] Reiniciar Spooler' -Result 'Cancelado' -Details 'Cancelado pelo usuário'
        return
    }

    try {
        Invoke-PlannedStep -Description 'Reiniciando serviço Spooler...' -CommandDisplay 'Restart-Service -Name Spooler -Force' -ScriptBlock {
            Restart-Service -Name 'Spooler' -Force -ErrorAction Stop
            Start-Sleep -Seconds 1
            $svc = Get-Service -Name 'Spooler'
            Write-Ok "Serviço Spooler agora está com status: $($svc.Status)"
        } | Out-Null

        if ($DryRun) {
            Write-AuditLog -Action '[4] Reiniciar Spooler' -Result 'Simulado' -Details 'Modo DryRun'
        } else {
            Write-AuditLog -Action '[4] Reiniciar Spooler' -Result 'Sucesso' -Details 'Serviço reiniciado'
        }
    } catch {
        Write-ErrMsg "Falha ao reiniciar Spooler: $($_.Exception.Message)"
        Write-AuditLog -Action '[4] Reiniciar Spooler' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [5] Renovar DHCP / Resetar Winsock
# ==============================================================================
function Invoke-NetworkReset {
    Write-Section '5. Renovar DHCP / Resetar Winsock'
    Write-WarnMsg 'ATENÇÃO: Esta ação pode causar QUEDA MOMENTÂNEA da conexão de rede!'
    Write-Host '  [1] Renovar DHCP apenas (ipconfig /release e /renew)'
    Write-Host '  [2] Resetar Winsock apenas (netsh winsock reset - requer reinicialização)'
    Write-Host '  [3] Executar ambos (DHCP + Winsock)'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma subopção').Trim()

    if ($sub -notin @('1', '2', '3')) {
        Write-Info 'Voltando ao menu principal.'
        return
    }

    if (-not (Confirm-Action -Prompt 'Confirma a execução com possível queda momentânea de rede?' -RequireSim)) {
        Write-Info 'Operação cancelada pelo usuário.'
        Write-AuditLog -Action "[5] Rede (sub=$sub)" -Result 'Cancelado' -Details 'Confirmação SIM não fornecida'
        return
    }

    if ($sub -in @('2', '3') -and $Script:HwModuleLoaded) {
        Offer-RestorePoint -Context 'Reset_Winsock'
    }

    try {
        if ($sub -in @('1', '3')) {
            Invoke-PlannedStep -Description 'Liberando endereço DHCP atual...' -CommandDisplay 'ipconfig /release' -ScriptBlock {
                ipconfig /release | Out-Host
            } | Out-Null

            Invoke-PlannedStep -Description 'Renovando endereço DHCP...' -CommandDisplay 'ipconfig /renew' -ScriptBlock {
                ipconfig /renew | Out-Host
            } | Out-Null
        }

        if ($sub -in @('2', '3')) {
            Invoke-PlannedStep -Description 'Resetando catálogo Winsock...' -CommandDisplay 'netsh winsock reset' -ScriptBlock {
                netsh winsock reset | Out-Host
                Write-WarnMsg 'Reinicie o computador para concluir o reset do Winsock.'
            } | Out-Null
        }

        if ($DryRun) {
            Write-AuditLog -Action "[5] Rede (sub=$sub)" -Result 'Simulado' -Details 'Modo DryRun'
        } else {
            Write-Ok 'Operação de rede concluída.'
            Write-AuditLog -Action "[5] Rede (sub=$sub)" -Result 'Sucesso' -Details 'Concluído'
        }
    } catch {
        Write-ErrMsg "Falha na operação de rede: $($_.Exception.Message)"
        Write-AuditLog -Action "[5] Rede (sub=$sub)" -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [6] Verificar integridade de imagem/arquivos (DISM / SFC)
# ==============================================================================
function Invoke-IntegrityCheck {
    Write-Section '6. Verificar Integridade de Imagem e Arquivos'
    Write-Host '  [1] DISM /CheckHealth (rápido, somente leitura - recomendado primeiro)'
    Write-Host '  [2] DISM /ScanHealth (pode levar vários minutos)'
    Write-Host '  [3] SFC /scannow (pode levar 5 a 20+ minutos)'
    Write-Host '  [4] Agendar DISM /CheckHealth + SFC /scannow no próximo boot/logon (Tarefa Agendada)'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma subopção').Trim()

    if ($sub -notin @('1', '2', '3', '4')) {
        Write-Info 'Voltando ao menu principal.'
        return
    }

    try {
        switch ($sub) {
            '1' {
                Invoke-PlannedStep -Description 'Executando DISM /CheckHealth...' -CommandDisplay 'DISM /Online /Cleanup-Image /CheckHealth' -ScriptBlock {
                    DISM.exe /Online /Cleanup-Image /CheckHealth | Out-Host
                } | Out-Null
            }
            '2' {
                Write-WarnMsg 'O DISM /ScanHealth pode levar vários minutos e consumir disco/CPU.'
                if (-not (Confirm-Action -Prompt 'Deseja continuar agora?')) {
                    Write-Info 'Cancelado.'
                    Write-AuditLog -Action '[6] DISM /ScanHealth' -Result 'Cancelado'
                    return
                }
                if ($Script:HwModuleLoaded) { Offer-RestorePoint -Context 'DISM_ScanHealth' }
                Invoke-PlannedStep -Description 'Executando DISM /ScanHealth...' -CommandDisplay 'DISM /Online /Cleanup-Image /ScanHealth' -ScriptBlock {
                    DISM.exe /Online /Cleanup-Image /ScanHealth | Out-Host
                } | Out-Null
            }
            '3' {
                Write-WarnMsg 'O SFC /scannow pode levar de 5 a 20+ minutos dependendo do disco.'
                if (-not (Confirm-Action -Prompt 'Deseja executar agora?')) {
                    Write-Info 'Cancelado.'
                    Write-AuditLog -Action '[6] SFC /scannow' -Result 'Cancelado'
                    return
                }
                if ($Script:HwModuleLoaded) { Offer-RestorePoint -Context 'SFC_Scannow' }
                Invoke-PlannedStep -Description 'Executando SFC /scannow...' -CommandDisplay 'sfc /scannow' -ScriptBlock {
                    sfc.exe /scannow | Out-Host
                } | Out-Null
            }
            '4' {
                $taskName = 'SuporteKit_Integridade'
                $cmdLog = Join-Path $Script:LogDir "Integridade_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
                $taskCmd = "cmd.exe /c `"DISM /Online /Cleanup-Image /CheckHealth > `"$cmdLog`" 2>&1 & sfc /scannow >> `"$cmdLog`" 2>&1`""
                Write-WarnMsg 'Será criada uma tarefa agendada única para executar no próximo início do sistema (como SYSTEM).'
                if (-not (Confirm-Action -Prompt "Confirmar criação da tarefa '$taskName'?")) {
                    Write-Info 'Cancelado.'
                    Write-AuditLog -Action '[6] Agendar integridade' -Result 'Cancelado'
                    return
                }
                Invoke-PlannedStep -Description 'Criando tarefa agendada para verificação no próximo boot...' -CommandDisplay "schtasks /Create /TN $taskName /TR `"$taskCmd`" /SC ONSTART /RU SYSTEM /F" -ScriptBlock {
                    Initialize-Directory -Path $Script:LogDir
                    schtasks.exe /Create /TN $taskName /TR $taskCmd /SC ONSTART /RU SYSTEM /F | Out-Host
                    Write-Ok "Tarefa '$taskName' agendada. Saída será gravada em: $cmdLog"
                } | Out-Null
            }
        }

        if ($DryRun) {
            Write-AuditLog -Action "[6] Integridade (sub=$sub)" -Result 'Simulado' -Details 'Modo DryRun'
        } else {
            Write-AuditLog -Action "[6] Integridade (sub=$sub)" -Result 'Sucesso' -Details 'Comando executado'
        }
    } catch {
        Write-ErrMsg "Falha na verificação de integridade: $($_.Exception.Message)"
        Write-AuditLog -Action "[6] Integridade (sub=$sub)" -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [7] Atalhos nativos do Windows
# ==============================================================================
function Invoke-NativeShortcuts {
    Write-Section '7. Atalhos Nativos do Windows'
    $shortcuts = @{
        '1' = @{ Label = 'Conexões de Rede (ncpa.cpl)';          Cmd = 'ncpa.cpl' }
        '2' = @{ Label = 'Informações do Sistema (msinfo32)';    Cmd = 'msinfo32.exe' }
        '3' = @{ Label = 'Visualizador de Eventos (eventvwr.msc)'; Cmd = 'eventvwr.msc' }
        '4' = @{ Label = 'Programas e Recursos (appwiz.cpl)';    Cmd = 'appwiz.cpl' }
        '5' = @{ Label = 'Serviços (services.msc)';              Cmd = 'services.msc' }
    }

    foreach ($k in ($shortcuts.Keys | Sort-Object)) {
        Write-Host "  [$k] $($shortcuts[$k].Label)"
    }
    Write-Host '  [0] Voltar'

    $sub = (Read-Host 'Qual atalho deseja abrir?').Trim()
    if (-not $shortcuts.ContainsKey($sub)) {
        Write-Info 'Voltando ao menu principal.'
        return
    }

    $chosen = $shortcuts[$sub]
    try {
        Invoke-PlannedStep -Description "Abrindo $($chosen.Label)..." -CommandDisplay "Start-Process $($chosen.Cmd)" -ScriptBlock {
            Start-Process -FilePath $chosen.Cmd
            Write-Ok "Atalho iniciado: $($chosen.Cmd)"
        } | Out-Null

        if ($DryRun) {
            Write-AuditLog -Action "[7] Atalho $($chosen.Cmd)" -Result 'Simulado' -Details 'Modo DryRun'
        } else {
            Write-AuditLog -Action "[7] Atalho $($chosen.Cmd)" -Result 'Sucesso' -Details $chosen.Cmd
        }
    } catch {
        Write-ErrMsg "Falha ao abrir $($chosen.Cmd): $($_.Exception.Message)"
        Write-AuditLog -Action "[7] Atalho $($chosen.Cmd)" -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Opção [8] Inventário rápido de software e atualizações (não-bloqueante)
# ==============================================================================
function Invoke-QuickInventory {
    Write-Section '8. Inventário Rápido de Software e Atualizações'

    if ($DryRun) {
        Write-DryMsg 'Leria softwares instalados via chaves Uninstall do Registro (HKLM/WOW6432Node/HKCU) — evita Win32_Product para não travar.'
        Write-DryMsg 'Leria últimas atualizações instaladas via Get-HotFix (ordenadas por InstalledOn).'
        Write-AuditLog -Action '[8] Inventário rápido' -Result 'Simulado' -Details 'Modo DryRun'
        return
    }

    try {
        Write-Info 'Lendo programas instalados (via Registro - rápido e seguro)...'
        $regPaths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $apps = @()
        foreach ($rp in $regPaths) {
            if (Test-Path -Path $rp) {
                $items = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue |
                    Where-Object { $_.PSObject.Properties['DisplayName'] -and -not [string]::IsNullOrWhiteSpace($_.DisplayName) } |
                    ForEach-Object {
                        [PSCustomObject]@{
                            Nome       = $_.DisplayName
                            Versao     = if ($_.PSObject.Properties['DisplayVersion']) { $_.DisplayVersion } else { '' }
                            Fabricante = if ($_.PSObject.Properties['Publisher'])      { $_.Publisher }      else { '' }
                        }
                    }
                if ($items) { $apps += $items }
            }
        }
        $apps = @($apps | Sort-Object Nome -Unique)

        Write-Host "`n--- Softwares Instalados (total: $($apps.Count) | exibindo até 25) ---" -ForegroundColor White
        $apps | Select-Object -First 25 | Format-Table Nome, Versao, Fabricante -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

        Write-Info 'Lendo últimas atualizações instaladas (HotFix)...'
        try {
            $hotfixes = Get-HotFix -ErrorAction Stop |
                Sort-Object -Property @{ Expression = { try { [datetime]$_.InstalledOn } catch { [datetime]::MinValue } } } -Descending |
                Select-Object -First 15 HotFixID, Description, InstalledOn
            Write-Host '--- Últimas Atualizações do Windows (até 15) ---' -ForegroundColor White
            $hotfixes | Format-Table HotFixID, Description, InstalledOn -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
        } catch {
            Write-WarnMsg "Não foi possível consultar HotFixes: $($_.Exception.Message)"
        }

        if (Confirm-Action -Prompt 'Deseja exportar o inventário completo em JSON para a pasta reports\?') {
            Initialize-Directory -Path $Script:ReportDir
            $invFile = Join-Path $Script:ReportDir "Inventario_$($Script:HostName)_$(Get-Date -Format 'yyyyMMdd_HHmmss').json"
            [PSCustomObject]@{
                GeradoEm  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                Hostname  = $Script:HostName
                Softwares = @($apps)
            } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $invFile -Encoding UTF8
            Write-Ok "Inventário exportado para: $invFile"
        }

        Write-AuditLog -Action '[8] Inventário rápido' -Result 'Sucesso' -Details "Softwares=$($apps.Count)"
    } catch {
        Write-ErrMsg "Falha no inventário rápido: $($_.Exception.Message)"
        Write-AuditLog -Action '[8] Inventário rápido' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Loop principal do menu
# ==============================================================================
function Show-Header {
    Clear-Host
    $isAdmin   = Test-IsAdmin
    $modeText  = if ($DryRun) { 'DRY-RUN (SIMULAÇÃO)' } else { 'NORMAL' }
    $modeColor = if ($DryRun) { 'Yellow' } else { 'Green' }
    $admText   = if ($isAdmin) { 'Administrador' } else { 'Sem elevação' }
    $admColor  = if ($isAdmin) { 'Green' } else { 'Yellow' }
    $bar       = '═' * $Script:UiWidth

    Write-Banner

    # Barra de status (com truncamento seguro para nunca quebrar a borda)
    $hostDisp = if ($Script:HostName.Length -gt 20) { $Script:HostName.Substring(0, 17) + '...' } else { $Script:HostName }
    $userDisp = if ($Script:UserName.Length -gt 30) { $Script:UserName.Substring(0, 27) + '...' } else { $Script:UserName }
    $admDisp  = if ($admText.Length -gt 14) { $admText.Substring(0, 11) + '...' } else { $admText }

    Write-Host "  ╔$bar╗" -ForegroundColor DarkCyan
    Write-Host '  ║  ' -NoNewline -ForegroundColor DarkCyan
    Write-Host 'HOST: ' -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-20}" -f $hostDisp) -NoNewline -ForegroundColor White
    Write-Host 'USUÁRIO: ' -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-31}" -f $userDisp) -NoNewline -ForegroundColor White
    Write-Host 'PRIVILÉGIO: ' -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-18}" -f $admDisp) -NoNewline -ForegroundColor $admColor
    Write-Host '║' -ForegroundColor DarkCyan

    $logShort = if ($Script:LogFile.Length -gt 62) { '...' + $Script:LogFile.Substring($Script:LogFile.Length - 59) } else { $Script:LogFile }
    Write-Host '  ║  ' -NoNewline -ForegroundColor DarkCyan
    Write-Host 'MODO: ' -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-20}" -f $modeText) -NoNewline -ForegroundColor $modeColor
    Write-Host 'LOG: ' -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-65}" -f $logShort) -NoNewline -ForegroundColor DarkGray
    Write-Host '║' -ForegroundColor DarkCyan

    Write-Host "  ╠$bar╣" -ForegroundColor DarkCyan
    Write-Host ("  ║  {0,-96}║" -f 'DIAGNÓSTICO E COLETA') -ForegroundColor Yellow
    Write-MenuItem -Key '1' -Title 'Diagnóstico rápido'          -Desc 'IP, DNS, ping/TCP, disco C:, uptime, Windows e serial'
    Write-MenuItem -Key '2' -Title 'Coletar pacote para ticket'  -Desc 'TXT, JSON, HTML visual e ZIP opcional (com log)'
    Write-MenuItem -Key '8' -Title 'Inventário rápido'           -Desc 'Softwares (Registro) e últimas atualizações (HotFix)'
    Write-MenuItem -Key '9' -Title 'Rede avançada'               -Desc 'Rotas, DNS, Path MTU, VPN/proxy, TLS e captura netsh' -KeyColor 'Magenta'
    Write-MenuItem -Key 'H' -Title 'Saúde de hardware'           -Desc 'Status SMART dos discos e relatório de bateria' -KeyColor 'Green'
    Write-MenuItem -Key 'D' -Title 'Drivers e reboot pendente'   -Desc 'Dispositivos com erro (PnP) e pendência de reinício' -KeyColor 'Green'

    Write-Host "  ╠$bar╣" -ForegroundColor DarkCyan
    Write-Host ("  ║  {0,-96}║" -f 'MANUTENÇÃO E FERRAMENTAS') -ForegroundColor Yellow
    Write-MenuItem -Key '3' -Title 'Limpar cache DNS'            -Desc 'Flush DNS e teste de resolução de domínios'
    Write-MenuItem -Key '4' -Title 'Reiniciar Spooler'           -Desc 'Reinicia o serviço de impressão (com confirmação)'
    Write-MenuItem -Key '5' -Title 'Renovar DHCP / Winsock'      -Desc 'Renova IP ou reseta Winsock (confirmação SIM)'
    Write-MenuItem -Key '6' -Title 'Integridade do sistema'      -Desc 'DISM /CheckHealth, /ScanHealth, SFC ou agendamento'
    Write-MenuItem -Key '7' -Title 'Atalhos nativos'             -Desc 'ncpa.cpl, msinfo32, eventvwr, appwiz e services.msc'
    Write-MenuItem -Key 'L' -Title 'Limpeza segura'              -Desc 'Temporários, cache Windows Update e Lixeira' -KeyColor 'Yellow'
    Write-MenuItem -Key 'P' -Title 'Ponto de restauração'        -Desc 'Cria ponto de restauração (Checkpoint-Computer)' -KeyColor 'Yellow'

    Write-Host "  ╠$bar╣" -ForegroundColor DarkCyan
    Write-MenuItem -Key '0' -Title 'Sair'                        -Desc 'Encerra o SuporteKit e fecha o log da sessão' -KeyColor 'Red'
    Write-Host "  ╚$bar╝" -ForegroundColor DarkCyan
    Write-Host ''
}

# Carrega módulos opcionais
$Script:NetModuleLoaded = $false
if (Test-Path -LiteralPath $Script:NetModule) {
    try {
        . $Script:NetModule
        $Script:NetModuleLoaded = $true
    } catch {
        Write-WarnMsg "Falha ao carregar NetworkModule.ps1: $($_.Exception.Message)"
        Write-AuditLog -Action 'Módulo Rede' -Result 'Erro' -Details $_.Exception.Message
    }
}

$Script:HwModuleLoaded = $false
if (Test-Path -LiteralPath $Script:HwModule) {
    try {
        . $Script:HwModule
        $Script:HwModuleLoaded = $true
    } catch {
        Write-WarnMsg "Falha ao carregar HardwareModule.ps1: $($_.Exception.Message)"
        Write-AuditLog -Action 'Módulo Hardware' -Result 'Erro' -Details $_.Exception.Message
    }
}

$Script:RepModuleLoaded = $false
if (Test-Path -LiteralPath $Script:RepModule) {
    try {
        . $Script:RepModule
        $Script:RepModuleLoaded = $true
    } catch {
        Write-WarnMsg "Falha ao carregar ReportModule.ps1: $($_.Exception.Message)"
        Write-AuditLog -Action 'Módulo Relatórios' -Result 'Erro' -Details $_.Exception.Message
    }
}

# Início da sessão
Write-AuditLog -Action 'Sessão' -Result 'Iniciada' -Details "SuporteKit v$($Script:Version) | Admin=$(Test-IsAdmin) | Action=$Action"

# Modo não-interativo (CLI / automação / RMM)
if ($Action -ne 'Menu') {
    try {
        switch ($Action) {
            'QuickDiagnostics' { Invoke-QuickDiagnostics }
            'TicketPackage'    { Invoke-CollectTicketPackage -AutoZip:$CreateZip -NonInteractive }
            'HardwareHealth'   { if ($Script:HwModuleLoaded) { Invoke-HardwareHealth } else { throw 'HardwareModule.ps1 indisponível.' } }
            'DriversAndReboot' { if ($Script:HwModuleLoaded) { Invoke-DriversAndRebootCheck } else { throw 'HardwareModule.ps1 indisponível.' } }
            'Cleanup'          { if ($Script:HwModuleLoaded) { Invoke-SafeCleanup } else { throw 'HardwareModule.ps1 indisponível.' } }
            'FlushDns'         { Invoke-FlushAndTestDns }
            'RestartSpooler'   {
                if ($DryRun) {
                    Write-DryMsg 'Reiniciaria o serviço Spooler (Restart-Service -Name Spooler -Force).'
                    Write-AuditLog -Action 'CLI RestartSpooler' -Result 'Simulado' -Details 'Modo DryRun'
                } else {
                    Restart-Service -Name 'Spooler' -Force -ErrorAction Stop
                    if (-not $Quiet) { Write-Ok 'Serviço Spooler reiniciado.' }
                    Write-AuditLog -Action 'CLI RestartSpooler' -Result 'Sucesso' -Details 'Modo CLI'
                }
            }
            'RestorePoint'     { if ($Script:HwModuleLoaded) { $null = New-SupportRestorePoint } else { throw 'HardwareModule.ps1 indisponível.' } }
        }
        Write-AuditLog -Action 'Sessão' -Result 'Encerrada' -Details "CLI Action=$Action"
        exit 0
    } catch {
        if (-not $Quiet) { Write-ErrMsg "Erro no modo CLI ($Action): $($_.Exception.Message)" }
        Write-AuditLog -Action 'Sessão' -Result 'ErroFatal' -Details "CLI Action=$Action | $($_.Exception.Message)"
        exit 1
    }
}

try {
    do {
        Show-Header
        $choice = (Read-Host '  Selecione uma opção').Trim().ToUpper()

        switch ($choice) {
            '1' { Invoke-QuickDiagnostics;     Pause-Menu }
            '2' { Invoke-CollectTicketPackage; Pause-Menu }
            '3' { Invoke-FlushAndTestDns;      Pause-Menu }
            '4' { Invoke-RestartSpooler;       Pause-Menu }
            '5' { Invoke-NetworkReset;         Pause-Menu }
            '6' { Invoke-IntegrityCheck;       Pause-Menu }
            '7' { Invoke-NativeShortcuts;      Pause-Menu }
            '8' { Invoke-QuickInventory;       Pause-Menu }
            '9' {
                if ($Script:NetModuleLoaded) {
                    Invoke-NetworkAdvancedMenu
                } else {
                    Write-ErrMsg "Módulo NetworkModule.ps1 não encontrado ou falhou ao carregar: $($Script:NetModule)"
                    Write-AuditLog -Action '[9] Rede avançada' -Result 'Erro' -Details 'NetworkModule.ps1 indisponível'
                    Pause-Menu
                }
            }
            'H' {
                if ($Script:HwModuleLoaded) { Invoke-HardwareHealth } else { Write-ErrMsg 'HardwareModule.ps1 indisponível.' }
                Pause-Menu
            }
            'D' {
                if ($Script:HwModuleLoaded) { Invoke-DriversAndRebootCheck } else { Write-ErrMsg 'HardwareModule.ps1 indisponível.' }
                Pause-Menu
            }
            'L' {
                if ($Script:HwModuleLoaded) { Invoke-SafeCleanup } else { Write-ErrMsg 'HardwareModule.ps1 indisponível.' }
                Pause-Menu
            }
            'P' {
                if ($Script:HwModuleLoaded) { $null = New-SupportRestorePoint } else { Write-ErrMsg 'HardwareModule.ps1 indisponível.' }
                Pause-Menu
            }
            '0' {
                Write-Info 'Encerrando SuporteKit. Até logo!'
                Write-AuditLog -Action 'Sessão' -Result 'Encerrada' -Details 'Saída solicitada pelo usuário'
            }
            default {
                Write-WarnMsg "Opção inválida: '$choice'."
                Start-Sleep -Seconds 1
            }
        }
    } while ($choice -ne '0')
} catch {
    Write-ErrMsg "Erro inesperado no menu principal: $($_.Exception.Message)"
    Write-AuditLog -Action 'Sessão' -Result 'ErroFatal' -Details $_.Exception.Message
    exit 1
}
